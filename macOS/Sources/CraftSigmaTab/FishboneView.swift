import AppKit
import SigmaCore
import SwiftUI

struct FishboneForm {
    struct Input: Equatable {
        var column: String?
        var text = ""

        var literals: [String] {
            text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }

        var arguments: String {
            column ?? literals.map(FishboneForm.quote).joined(separator: " ")
        }

        func labels(in columns: [Column]) -> [String] {
            guard let column else { return literals }
            guard let source = columns.first(where: { $0.id == column }) else { return [] }
            return source.values.prefix(source.dataRowCount).compactMap {
                if case .text(let label) = $0, !label.isEmpty { return label }
                return nil
            }
        }
    }

    struct Branch {
        var name: String
        var input = Input()
        var children: [Int: Input] = [:]
    }

    var effect = ""
    var title = ""
    var noLabels = false
    var noEmpty = false
    var branches = Fishbone.defaultLabels.map { Branch(name: $0) }

    private static func quote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    var commands: [String] {
        var commands = ["FISHBONE"]
        if !effect.isEmpty { commands.append("EFFECT " + Self.quote(effect)) }
        if !title.isEmpty { commands.append("TITLE " + Self.quote(title)) }
        if noLabels { commands.append("NOLABELS") }
        if noEmpty { commands.append("NOEMPTY") }
        for (index, branch) in branches.enumerated() {
            let number = index + 1
            let defaultName = index < Fishbone.defaultLabels.count ? Fishbone.defaultLabels[index] : ""
            if !noLabels, branch.name != defaultName {
                commands.append("NAME \(number) " + Self.quote(branch.name))
            }
            let arguments = branch.input.arguments
            guard !arguments.isEmpty else { continue }
            commands.append("BRANCH \(number) " + arguments)
            for position in branch.children.keys.sorted() {
                guard let children = branch.children[position]?.arguments, !children.isEmpty else { continue }
                commands.append("SUBBRANCH \(position + 1) " + children)
            }
        }
        return commands
    }
}

struct FishboneFields: View {
    let columns: [Column]
    @Binding var form: FishboneForm

    var body: some View {
        TextField("Следствие", text: $form.effect)
        TextField("Заголовок", text: $form.title)
        Toggle("Скрыть метки ветвей", isOn: $form.noLabels)
        Toggle("Скрыть пустые ветви", isOn: $form.noEmpty)
        ForEach(form.branches.indices, id: \.self) { index in
            let name = form.branches[index].name
            let input = form.branches[index].input
            let causes = input.labels(in: columns)
            DisclosureGroup(name.isEmpty || form.noLabels ? "Ветвь \(index + 1)" : name) {
                if !form.noLabels { TextField("Метка ветви", text: $form.branches[index].name) }
                causeInput($form.branches[index].input)
                    .onChange(of: input) { form.branches[index].children.removeAll() }
                if !causes.isEmpty {
                    DisclosureGroup("Подпричины") {
                        ForEach(causes.indices, id: \.self) { position in
                            let child = Binding(
                                get: { form.branches[index].children[position, default: FishboneForm.Input()] },
                                set: { form.branches[index].children[position] = $0 }
                            )
                            DisclosureGroup(causes[position]) { causeInput(child) }
                        }
                    }
                }
            }
        }
        if form.branches.count < 10 {
            Button("Добавить ветвь") { form.branches.append(.init(name: "")) }
        }
    }

    private func causeInput(_ input: Binding<FishboneForm.Input>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Причины", selection: input.column) {
                Text("Ввести вручную").tag(String?.none)
                ForEach(columns) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
            }
            if input.column.wrappedValue == nil {
                TextField("По одной причине на строку", text: input.text, axis: .vertical)
                    .lineLimit(2...4)
            }
        }
        .padding(.vertical, 5)
    }
}

struct FishboneView: View {
    let chart: Fishbone
    private let branchWidth = 194.0
    private let rowHeight = 20.0
    private let padding = 12.0

    var body: some View {
        ScrollView(.horizontal) { diagram }
            .accessibilityLabel("Причинно-следственная диаграмма")
    }

    private var diagram: some View {
        let top = chart.branches.filter { !$0.number.isMultiple(of: 2) }.reversed()
        let bottom = chart.branches.filter { $0.number.isMultiple(of: 2) }.reversed()
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                branchRow(Array(top), atTop: true)
                Rectangle().fill(.tint).frame(height: 2)
                branchRow(Array(bottom), atTop: false)
            }
            .frame(width: Double(max(1, top.count, bottom.count)) * branchWidth)
            Image(systemName: "arrowtriangle.right.fill")
                .font(.caption)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            if !chart.effect.isEmpty {
                Text(chart.effect).font(.headline)
                    .fixedSize()
                    .padding(.leading, 10)
                    .accessibilityLabel("Следствие: \(chart.effect)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
    }

    @MainActor static func save(_ export: SessionCommands.GraphExport, beside project: URL?) throws {
        guard case .fishbone(let chart, let title, let format, let dpi) = export.plot else {
            throw SigmaError.invalid("GSAVE не получил диаграмму Исикавы.")
        }
        let figure = VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.semibold))
            Self(chart: chart).diagram
        }
        .padding(20)
        .fixedSize()
        .background(.white)
        .tint(.teal)
        .environment(\.colorScheme, .light)
        let destination = SessionGraphFile.url(for: export.path, beside: project, fileExtension: format.fileExtension)
        try SessionGraphFile.write(to: [destination]) { _ in
            let size = NSHostingView(rootView: figure).fittingSize
            let scale = (dpi ?? 144) / 72
            guard size.width * size.height * scale * scale <= 40_000_000 else { return nil }
            return SessionGraphFile.raster(figure, format: format, dpi: dpi)
        }
    }

    private func branchRow(_ branches: [Fishbone.Branch], atTop: Bool) -> some View {
        HStack(alignment: atTop ? .bottom : .top, spacing: 0) {
            ForEach(branches, id: \.number) { branch in
                branchView(branch, atTop: atTop)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func branchView(_ branch: Fishbone.Branch, atTop: Bool) -> some View {
        let height = Double(1 + branch.causes.reduce(0) { $0 + 1 + $1.subcauses.count }) * rowHeight + padding
        return VStack(alignment: .leading, spacing: 0) {
            if !atTop { Color.clear.frame(height: padding) }
            Text(branch.label)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .help(branch.label)
                .frame(height: rowHeight)
                .accessibilityHidden(branch.label.isEmpty)
            ForEach(branch.causes.indices, id: \.self) { index in
                let cause = branch.causes[index]
                Text(cause.label)
                    .font(.callout)
                    .lineLimit(1)
                    .help(cause.label)
                    .frame(height: rowHeight)
                ForEach(cause.subcauses.indices, id: \.self) { child in
                    Text(cause.subcauses[child])
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(cause.subcauses[child])
                        .frame(height: rowHeight)
                        .padding(.leading, 12)
                }
            }
            if atTop { Color.clear.frame(height: padding) }
        }
        .padding(.leading, 58)
        .padding(.trailing, 12)
        .frame(width: branchWidth, alignment: .leading)
        .background(alignment: .leading) {
            Path { path in
                let firstX = atTop ? 8.0 : 34.0
                let lastX = atTop ? 34.0 : 8.0
                path.move(to: CGPoint(x: firstX, y: 0))
                path.addLine(to: CGPoint(x: lastX, y: height))
                var y = 1.5 * rowHeight + (atTop ? 0 : padding)
                for cause in branch.causes {
                    let x = firstX + (lastX - firstX) * y / height
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: 54, y: y))
                    for _ in cause.subcauses {
                        y += rowHeight
                        path.move(to: CGPoint(x: 49, y: y - rowHeight))
                        path.addLine(to: CGPoint(x: 49, y: y))
                        path.addLine(to: CGPoint(x: 66, y: y))
                    }
                    y += rowHeight
                }
            }
            .stroke(.tint, lineWidth: 1.35)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
    }
}
