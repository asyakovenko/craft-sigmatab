import SigmaCore
import SwiftUI

struct ManageConditionalFormatsDialog: View {
    struct Request: Hashable, Codable {
        let projectID: UUID
        let sheetID: Int
        var columnID: String? = nil
    }

    private typealias Rule = WorksheetConditionalFormat.ManagedRule

    let workspace: Workspace
    let request: Request
    @Environment(\.dismiss) private var dismiss
    @State private var originalColumns: [Column]
    @State private var originalRules: [String: [Rule]]
    @State private var changes: [String: [Rule]] = [:]
    @State private var source: String
    @State private var selected: Int?
    @State private var styleEdit: Rule?
    @State private var issue: String?

    init(workspace: Workspace, request: Request, sheet: Worksheet) {
        self.workspace = workspace
        self.request = request
        let available = sheet.columns.filter(\.hasConditionalFormatting)
        let originals = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0.managedConditionalFormats) })
        let preferred = request.columnID.flatMap { id in available.first { $0.id == id } }
        let source = (preferred ?? available.first)?.id ?? ""
        _originalColumns = State(initialValue: available)
        _originalRules = State(initialValue: originals)
        _source = State(initialValue: source)
        _selected = State(initialValue: originals[source]?.first?.id)
    }

    private var rules: [Rule] { changes[source] ?? originalRules[source] ?? [] }
    private var selectedIndex: Int? { rules.firstIndex { $0.id == selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Столбец", selection: $source) {
                ForEach(originalColumns) { column in
                    Text(column.name == column.id ? column.id : "\(column.id) · \(column.name)").tag(column.id)
                }
            }
            HStack(spacing: 9) {
                Button("Выше", systemImage: "arrow.up") { move(-1) }
                    .disabled(selectedIndex.map { $0 == 0 } ?? true)
                Button("Ниже", systemImage: "arrow.down") { move(1) }
                    .disabled(selectedIndex.map { $0 == rules.count - 1 } ?? true)
                Button("Удалить", systemImage: "trash", action: removeSelected)
                    .disabled(selectedIndex == nil)
                Spacer()
                Button("Сбросить") {
                    changes.removeValue(forKey: source)
                    selected = rules.first?.id
                }.disabled(changes[source] == nil)
            }
            List(selection: $selected) {
                ForEach(rules) { rule in
                    Text(rule.title).lineLimit(2).tag(rule.id)
                }
            }
            .listStyle(.bordered)
            .frame(height: 188)
            .accessibilityLabel("Правила по приоритету")
            .overlay {
                if rules.isEmpty { Text("Нет правил в столбце").foregroundStyle(.secondary).allowsHitTesting(false) }
            }
            HStack {
                if let selectedIndex, let style = rules[selectedIndex].style {
                    ConditionalFormatPreview(style: style)
                }
                Spacer()
                Button("Оформление…") {
                    if let selectedIndex { styleEdit = rules[selectedIndex] }
                }.disabled(selectedIndex.flatMap { rules[$0].style } == nil)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Link("Справка Minitab", destination: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/how-to/apply-conditional-formatting-to-cells/manage-conditional-formatting-rules/")!)
                Spacer()
                Button("Отменить", role: .cancel) { dismiss() }
                Button("Применить", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(workspace.loading || workspace.sessionTask != nil)
            }
        }
        .frame(width: 490)
        .padding(20)
        .onChange(of: source) { selected = rules.first?.id }
        .sheet(item: $styleEdit) { rule in
            if let style = rule.style {
                RuleStyleDialog(style: style) { updated in
                    var edited = rules
                    guard let index = edited.firstIndex(where: { $0.id == rule.id }) else { return }
                    edited[index].style = updated
                    stage(edited)
                }
            }
        }
    }

    private func stage(_ ordered: [Rule]) {
        changes[source] = ordered == originalRules[source] ? nil : ordered
    }

    private func move(_ offset: Int) {
        guard let index = selectedIndex, rules.indices.contains(index + offset) else { return }
        var edited = rules
        edited.swapAt(index, index + offset)
        stage(edited)
    }

    private func removeSelected() {
        guard let index = selectedIndex else { return }
        var edited = rules
        edited.remove(at: index)
        stage(edited)
        selected = edited.isEmpty ? nil : edited[min(index, edited.count - 1)].id
    }

    private func apply() {
        guard !changes.isEmpty else { dismiss(); return }
        var applied = false
        workspace.changeWorkbook("Управление правилами подсветки", keepSourceResult: true) { workbook in
            guard workspace.projectID == request.projectID,
                  var draft = workbook.sheets.first(where: { $0.id == request.sheetID }) else {
                throw SigmaError.invalid("Исходный лист больше недоступен.")
            }
            for original in originalColumns {
                guard let edited = changes[original.id] else { continue }
                guard let index = draft.columns.firstIndex(where: { $0.id == original.id }) else {
                    throw SigmaError.invalid("Столбец «\(original.name)» удалён.")
                }
                try draft.columns[index].replaceConditionalFormatRules(edited, basedOn: original)
            }
            try workbook.replaceSheet(draft)
            applied = true
            return workspace.activeSheetID
        }
        if applied { dismiss() }
        else { issue = workspace.error ?? "Правила не удалось сохранить." }
    }
}

private struct RuleStyleDialog: View {
    @State var style: WorksheetConditionalFormat.Style
    let apply: (WorksheetConditionalFormat.Style) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Оформление правила").font(.headline)
            Form {
                ConditionalFormatColorPicker(label: "Заливка", selected: color(\.fill), sessionNumbers: false)
                ConditionalFormatColorPicker(label: "Цвет текста", selected: color(\.text), sessionNumbers: false)
                Toggle("Полужирный", isOn: flag(\.bold))
                Toggle("Курсив", isOn: flag(\.italic))
                Toggle("Подчёркнутый", isOn: flag(\.underline))
            }
            ConditionalFormatPreview(style: style)
            HStack {
                Spacer()
                Button("Отменить", role: .cancel) { dismiss() }
                Button("Применить") { apply(style); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 355)
    }

    private func color(_ keyPath: WritableKeyPath<WorksheetConditionalFormat.Style, Int?>) -> Binding<Int> {
        Binding(get: { style[keyPath: keyPath] ?? -1 }, set: { style[keyPath: keyPath] = $0 < 0 ? nil : $0 })
    }

    private func flag(_ keyPath: WritableKeyPath<WorksheetConditionalFormat.Style, Bool?>) -> Binding<Bool> {
        Binding(get: { style[keyPath: keyPath] == true }, set: { style[keyPath: keyPath] = $0 })
    }
}

private struct ConditionalFormatPreview: View {
    let style: WorksheetConditionalFormat.Style

    var body: some View {
        Text("Aa Бб 123")
            .bold(style.bold == true)
            .italic(style.italic == true)
            .underline(style.underline == true)
            .foregroundStyle(style.text.flatMap(ConditionalFormatColorPicker.color) ?? Color.primary)
            .padding(.vertical, 7)
            .padding(.horizontal, 13)
            .background(style.fill.flatMap(ConditionalFormatColorPicker.color) ?? Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor)))
            .accessibilityLabel("Предпросмотр оформления")
    }
}
