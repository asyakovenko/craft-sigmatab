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
    var windowTitle = ""
    var noLabels = false
    var noEmpty = false
    var branches = Fishbone.defaultLabels.map { Branch(name: $0) }
    var ellipses: [Fishbone.Ellipse] = []

    init() {}

    init(options: Fishbone.Options) {
        func input(_ source: Fishbone.Options.Input?) -> Input {
            switch source {
            case nil: return Input()
            case .column(let id): return Input(column: id)
            case .literals(let values): return Input(text: values.joined(separator: "\n"))
            }
        }

        effect = options.effect
        title = options.title ?? ""
        windowTitle = options.windowTitle ?? ""
        noLabels = options.hideLabels
        noEmpty = options.hideEmpty
        ellipses = options.ellipses
        let count = max(Fishbone.defaultLabels.count, options.branches.keys.max() ?? 0)
        branches = (1...count).map { number in
            let branch = options.branches[number]
            let fallback = Self.defaultLabel(at: number - 1)
            let children = (branch?.children ?? [:]).reduce(into: [Int: Input]()) { result, item in
                result[item.key - 1] = input(item.value)
            }
            return Branch(name: branch?.name ?? fallback, input: input(branch?.input), children: children)
        }
    }

    static func defaultLabel(at index: Int) -> String {
        Fishbone.defaultLabels.indices.contains(index) ? Fishbone.defaultLabels[index] : ""
    }

    private static func quote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    var commands: [String] {
        var commands = ["FISHBONE"]
        if !effect.isEmpty { commands.append("EFFECT " + Self.quote(effect)) }
        if !title.isEmpty { commands.append("TITLE " + Self.quote(title)) }
        if !windowTitle.isEmpty { commands.append("WTITLE " + Self.quote(windowTitle)) }
        if noLabels { commands.append("NOLABELS") }
        if noEmpty { commands.append("NOEMPTY") }
        for (index, branch) in branches.enumerated() {
            let number = index + 1
            let defaultName = Self.defaultLabel(at: index)
            if branch.name != defaultName {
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
        commands += ellipses.flatMap(\.commands)
        return commands
    }
}

struct FishboneFields: View {
    let columns: [Column]
    @Binding var form: FishboneForm

    var body: some View {
        LabeledContent("Следствие") { TextField("Следствие", text: $form.effect).labelsHidden() }
        LabeledContent("Заголовок") { TextField("Заголовок", text: $form.title).labelsHidden() }
        Toggle("Скрыть стандартные метки", isOn: $form.noLabels)
        Toggle("Скрыть пустые ветви", isOn: $form.noEmpty)
        ForEach(form.branches.indices, id: \.self) { index in
            let name = form.branches[index].name
            let input = form.branches[index].input
            let causes = input.labels(in: columns)
            let hideLabel = name.isEmpty || (form.noLabels && name == FishboneForm.defaultLabel(at: index))
            DisclosureGroup(hideLabel ? "Ветвь \(index + 1)" : name) {
                LabeledContent("Метка ветви") {
                    TextField("Метка ветви", text: $form.branches[index].name).labelsHidden()
                }
                causeInput($form.branches[index].input)
                    .onChange(of: input) { previous, next in
                        if previous.column != next.column {
                            form.branches[index].children.removeAll()
                        } else {
                            let count = next.labels(in: columns).count
                            form.branches[index].children = form.branches[index].children.filter { $0.key < count }
                        }
                    }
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

struct FishboneOptionsDialog: View {
    @Environment(\.dismiss) private var dismiss
    @State private var form: FishboneForm
    @State private var issue: String?
    let columns: [Column]
    let apply: ([String]) throws -> Void

    init(options: Fishbone.Options, source: Worksheet, apply: @escaping ([String]) throws -> Void) {
        _form = State(initialValue: FishboneForm(options: options))
        columns = source.columns.filter { $0.kind == .text }
        self.apply = apply
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Параметры диаграммы Исикавы").font(.title2.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FishboneFields(columns: columns, form: $form)
                    LabeledContent("Название отчёта") {
                        TextField("Название отчёта", text: $form.windowTitle).labelsHidden()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
            }
            .frame(maxHeight: 440)
            if let issue { Text(issue).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }
                Button("Применить") {
                    do {
                        try apply(form.commands)
                        dismiss()
                    } catch {
                        issue = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 490)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct FishboneView: View {
    let chart: Fishbone
    var changeEllipses: (([Fishbone.Ellipse]) -> Void)? = nil
    @State private var drawing = false
    @State private var outline = Fishbone.Ellipse.Ink.red
    @GestureState private var draft: Fishbone.Ellipse?
    private enum Spine: AlignmentID {
        static func defaultValue(in dimensions: ViewDimensions) -> CGFloat { dimensions[VerticalAlignment.center] }
    }

    private static let spine = VerticalAlignment(Spine.self)
    private let branchWidth = 230.0
    private let rowHeight = 20.0
    private let padding = 12.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let changeEllipses {
                HStack {
                    Button(drawing ? "Завершить разметку" : "Добавить эллипс…") { drawing.toggle() }
                    if drawing {
                        Picker("Контур", selection: $outline) {
                            Text("Красный").tag(Fishbone.Ellipse.Ink.red)
                            Text("Чёрный").tag(Fishbone.Ellipse.Ink.black)
                            Text("Синий").tag(Fishbone.Ellipse.Ink.blue)
                        }
                        .fixedSize()
                        Text("Протяните указатель по диаграмме").font(.caption).foregroundStyle(.secondary)
                    }
                    if !chart.ellipses.isEmpty {
                        Menu("Удалить эллипс") {
                            ForEach(chart.ellipses.indices, id: \.self) { index in
                                Button("Эллипс \(index + 1)") {
                                    var next = chart.ellipses
                                    next.remove(at: index)
                                    changeEllipses(next)
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            ScrollView(.horizontal) { annotatedDiagram }
                .accessibilityLabel("Причинно-следственная диаграмма")
        }
    }

    private var annotatedDiagram: some View {
        diagram.overlay {
            GeometryReader { geometry in
                Canvas { context, size in
                    for ellipse in chart.ellipses { draw(ellipse, in: context, size: size) }
                    if let draft { draw(draft, in: context, size: size) }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                if drawing, let changeEllipses {
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 3)
                            .updating($draft) { drag, state, _ in state = ellipse(for: drag, size: geometry.size) }
                            .onEnded { drag in
                                if let ellipse = ellipse(for: drag, size: geometry.size) {
                                    changeEllipses(chart.ellipses + [ellipse])
                                }
                            })
                }
            }
        }
    }

    private func ellipse(for drag: DragGesture.Value, size: CGSize) -> Fishbone.Ellipse? {
        guard size.width > 0, size.height > 0 else { return nil }
        func unit(_ point: CGPoint) -> (Double, Double) {
            (min(1, max(0, point.x / size.width)), min(1, max(0, 1 - point.y / size.height)))
        }
        let start = unit(drag.startLocation), end = unit(drag.location)
        return try? .init(coordinates: [min(start.0, end.0), min(start.1, end.1),
                                        max(start.0, end.0), max(start.1, end.1)], edge: outline, lineWidth: 1.8)
    }

    private func draw(_ ellipse: Fishbone.Ellipse, in context: GraphicsContext, size: CGSize) {
        let coordinates = ellipse.coordinates
        let transform = CGAffineTransform(
            a: (coordinates[2] - coordinates[0]) * size.width, b: (coordinates[1] - coordinates[3]) * size.height,
            c: (coordinates[6] - coordinates[0]) * size.width, d: (coordinates[1] - coordinates[7]) * size.height,
            tx: coordinates[0] * size.width, ty: (1 - coordinates[1]) * size.height
        )
        let path = Path(ellipseIn: CGRect(x: 0, y: 0, width: 1, height: 1)).applying(transform)
        if ellipse.isFilled { context.fill(path, with: .color(color(ellipse.fill))) }
        if ellipse.lineType != 0 {
            let dashes: [[CGFloat]] = [[], [], [5, 3], [1, 3], [6, 3, 1, 3],
                                       [6, 3, 1, 3, 1, 3], [6, 3, 1, 3, 1, 3, 1, 3], [10, 4]]
            context.stroke(path, with: .color(color(ellipse.edge)),
                           style: StrokeStyle(lineWidth: min(ellipse.lineWidth, max(size.width, size.height)),
                                              dash: dashes[ellipse.lineType]))
        }
    }

    private func color(_ ink: Fishbone.Ellipse.Ink) -> Color {
        switch ink {
        case .black: .black
        case .gray: .gray
        case .white: .white
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .teal: .teal
        case .blue: .blue
        case .purple: .purple
        case .green: .green
        }
    }

    private var diagram: some View {
        let top = chart.branches.filter { !$0.number.isMultiple(of: 2) }.reversed()
        let bottom = chart.branches.filter { $0.number.isMultiple(of: 2) }.reversed()
        let spineHeight: CGFloat = CGFloat((top.map { branchHeight($0) }.max() ?? 0) + 1)
        return HStack(alignment: Self.spine, spacing: 0) {
            VStack(spacing: 0) {
                branchRow(Array(top), atTop: true)
                Rectangle().fill(.tint).frame(height: 2)
                branchRow(Array(bottom), atTop: false)
            }
            .frame(width: Double(max(1, top.count, bottom.count)) * branchWidth)
            .alignmentGuide(Self.spine) { _ in spineHeight }
            Image(systemName: "arrowtriangle.right.fill")
                .font(.caption)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            if !chart.effect.isEmpty {
                Text(chart.effectLabel).font(.headline)
                    .help(chart.effect)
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
            Self(chart: chart).annotatedDiagram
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
            switch format {
            case .raster(let raster): return SessionGraphFile.raster(figure, format: raster, dpi: dpi)
            case .emf: return try SessionGraphFile.emf(figure, dpi: dpi)
            }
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

    private func branchHeight(_ branch: Fishbone.Branch) -> Double {
        Double(1 + branch.causes.reduce(0) { $0 + 1 + $1.subcauses.count }) * rowHeight + padding
    }

    private func branchView(_ branch: Fishbone.Branch, atTop: Bool) -> some View {
        let height = branchHeight(branch)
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
