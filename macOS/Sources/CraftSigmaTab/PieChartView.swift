import SigmaCore
import SwiftUI

struct PieChartForm {
    var category: String?
    var summary: String?
    var frequency: String?
    var groups = Set<String>()
    var style = PieChart.Style.pie
    var order = PieChart.Order.original
    var combinedPercent = ""
    var angle = ""
    var omitsMissing = false
    var legend = true
    var categoryLabel = false
    var quantityLabel = false
    var percentLabel = false

    func commands(columns: [Column], number: (String, String) throws -> Double) throws -> [String] {
        guard let category, columns.contains(where: { $0.id == category }) else {
            throw SigmaError.invalid("Выберите столбец категорий.")
        }
        if let summary {
            guard let column = columns.first(where: { $0.id == summary }) else {
                throw SigmaError.invalid("На листе больше нет выбранного столбца. Выберите столбец значений заново или укажите «Подсчитать строки».")
            }
            guard column.kind != .text else {
                throw SigmaError.invalid("Для значений нельзя выбрать текстовый столбец.")
            }
        }
        if let frequency {
            guard let column = columns.first(where: { $0.id == frequency }) else {
                throw SigmaError.invalid("На листе больше нет выбранного столбца. Выберите столбец частот заново или укажите «Без частот».")
            }
            guard column.kind == .numeric else {
                throw SigmaError.invalid("Для частот выберите числовой столбец.")
            }
        }
        let grouping = columns.filter { groups.contains($0.id) }.map(\.id)
        guard grouping.count == groups.count else {
            throw SigmaError.invalid("Уберите отсутствующие столбцы группировки в разделе «Панели по группам».")
        }
        guard grouping.count <= 3 else { throw SigmaError.invalid("Выберите до трёх столбцов группировки.") }
        var lines = ["PIECHART " + (summary.map { $0 + " * " } ?? "") + category]
        if !grouping.isEmpty { lines.append("PANEL " + grouping.joined(separator: " ")) }
        if let frequency { lines.append("FREQUENCY " + frequency) }
        if style == .donut { lines.append("DONUT") }
        if style == .semicircle { lines.append("SEMICIRCLE") }
        if order == .increasing { lines.append("INCREASING") }
        if order == .decreasing { lines.append("DECREASING") }
        if !combinedPercent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("COMBINE " + String(try number(combinedPercent, "Объединить доли не больше, %")))
        }
        if !angle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("START " + String(try number(angle, "Начальный угол")))
        }
        if omitsMissing { lines.append("NOMISS") }
        if !legend { lines.append("NOLEGEND") }
        if categoryLabel || quantityLabel || percentLabel {
            lines.append("SLABEL")
            if categoryLabel { lines.append("PCATEGORY") }
            if quantityLabel { lines.append("PFREQUENCY") }
            if percentLabel { lines.append("PERCENT") }
        }
        return lines
    }
}

struct PieChartOptionsFields: View {
    @Binding var form: PieChartForm

    var body: some View {
        Picker("Форма", selection: $form.style) {
            ForEach(PieChart.Style.allCases, id: \.self) { style in Text(style.title).tag(style) }
        }
        DisclosureGroup("Секторы и подписи") {
            Picker("Порядок", selection: $form.order) {
                ForEach(PieChart.Order.allCases, id: \.self) { order in Text(order.title).tag(order) }
            }
            field("Объединить доли не больше, %", text: $form.combinedPercent)
            field("Начальный угол, °", text: $form.angle)
            Toggle("Легенда со значениями", isOn: $form.legend)
            Toggle("Подписать категории", isOn: $form.categoryLabel)
            Toggle("Подписать значения", isOn: $form.quantityLabel)
            Toggle("Подписать проценты", isOn: $form.percentLabel)
            Toggle("Исключить пропуски", isOn: $form.omitsMissing)
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout)
            TextField(title, text: text, prompt: Text("По умолчанию"))
                .textFieldStyle(.roundedBorder)
        }
    }
}

struct PieChartView: View {
    let chart: PieChart
    let accent: Color

    private var colors: [Color] { [accent, .orange, .indigo, .green, .pink, .cyan, .brown, .purple] }

    var body: some View {
        let columns = min(chart.panels.count, chart.columns ?? 2)
        if columns > 3 {
            ScrollView(.horizontal) { panels(columns: columns).frame(minWidth: CGFloat(columns) * 146) }
        } else {
            panels(columns: columns)
        }
    }

    private func panels(columns: Int) -> some View {
        let spacing = chart.margin.map { CGFloat($0) * 180 } ?? 16
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 125), spacing: spacing, alignment: .top), count: columns),
                         alignment: .leading, spacing: 14) {
            ForEach(chart.panels.indices, id: \.self) { index in
                let panel = chart.panels[index]
                VStack(alignment: .leading, spacing: 8) {
                    if !panel.name.isEmpty { Text(panel.name).font(.headline).accessibilityAddTraits(.isHeader) }
                    wedges(panel).frame(height: 198)
                    if chart.legend {
                        ForEach(panel.slices.indices, id: \.self) { item in
                            let slice = panel.slices[item]
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Circle().fill(color(slice)).frame(width: 8, height: 8).accessibilityHidden(true)
                                Text(slice.name).lineLimit(1).help(slice.name)
                                Spacer(minLength: 4)
                                Text("\(amount(slice)) · \(percent(slice))").monospacedDigit()
                            }
                            .font(.caption)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func color(_ slice: PieChart.Slice) -> Color { colors[slice.colorIndex % colors.count] }
    private func percent(_ slice: PieChart.Slice) -> String { slice.fraction.formatted(.percent.precision(.fractionLength(1))) }
    private func amount(_ slice: PieChart.Slice) -> String { Cell.number(slice.amount).text }

    private func wedges(_ panel: PieChart.Panel) -> some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = max(0, Double(min(size.width, size.height)) / 2 - 4) * chart.diameter
            let inner = chart.style == .pie ? 0 : radius * 0.54
            let sweep = chart.style == .semicircle ? 180.0 : 360.0
            let start = (chart.style == .semicircle ? -90.0 : 0) - chart.angle
            var before = 0.0
            for (index, slice) in panel.slices.enumerated() {
                let startAngle = start + sweep * before
                before += slice.fraction
                let endAngle = start + sweep * (index == panel.slices.count - 1 ? 1 : before)
                guard endAngle > startAngle else { continue }
                let shape = wedge(center: center, radius: radius, inner: inner, from: startAngle, to: endAngle)
                context.fill(shape, with: .color(color(slice)))
                context.stroke(shape, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 1)
                let label = label(for: slice)
                if !label.isEmpty, radius > 32, slice.fraction * sweep >= 32 {
                    let location = point(center: center, radius: (radius + inner) / (inner == 0 ? 1.55 : 2),
                                         degrees: (startAngle + endAngle) / 2)
                    context.draw(Text(label).font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white), at: location)
                }
            }
        }
        .accessibilityLabel(panel.name.isEmpty ? "Круговая диаграмма" : panel.name)
        .accessibilityValue(chart.legend ? "" : panel.slices.map { "\($0.name) \(amount($0)), \(percent($0))" }.joined(separator: ". "))
    }

    private func label(for slice: PieChart.Slice) -> String {
        var values: [String] = []
        if chart.labels.contains(.category) { values.append(String(slice.name.prefix(17))) }
        if chart.labels.contains(.amount) { values.append(amount(slice)) }
        if chart.labels.contains(.percent) { values.append(percent(slice)) }
        return values.joined(separator: "\n")
    }

    private func point(center: CGPoint, radius: Double, degrees: Double) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(x: center.x + radius * cos(radians), y: center.y + radius * sin(radians))
    }

    private func wedge(center: CGPoint, radius: Double, inner: Double, from start: Double, to end: Double) -> Path {
        let startAngle = Angle.degrees(start)
        let middle = Angle.degrees((start + end) / 2)
        let endAngle = Angle.degrees(end)
        return Path { path in
            path.move(to: inner > 0 ? point(center: center, radius: inner, degrees: start) : center)
            path.addLine(to: point(center: center, radius: radius, degrees: start))
            path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: middle, clockwise: false)
            path.addArc(center: center, radius: radius, startAngle: middle, endAngle: endAngle, clockwise: false)
            if inner > 0 {
                path.addLine(to: point(center: center, radius: inner, degrees: end))
                path.addArc(center: center, radius: inner, startAngle: endAngle, endAngle: middle, clockwise: true)
                path.addArc(center: center, radius: inner, startAngle: middle, endAngle: startAngle, clockwise: true)
            }
            path.closeSubpath()
        }
    }
}
