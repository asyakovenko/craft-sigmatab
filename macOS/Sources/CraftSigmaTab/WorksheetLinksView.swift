import SigmaCore
import SwiftUI

struct WorksheetLinksView: View {
    let workspace: Workspace
    let projectID: UUID
    let sheetID: Int
    let title: String

    private struct Draft {
        var id = UUID()
        var source: URL?
        var sourceSheet = ""
        var range = ""
        var anchor = "C1"
        var mode = ExternalDataTransfer.Mode.replace
        var priority = 16
        var enabled = true

        init() {}
        init(_ link: WorksheetDataLink) {
            id = link.id
            source = link.source
            sourceSheet = link.sourceSheet
            range = link.range
            anchor = "C\(link.anchor)"
            mode = link.mode
            priority = link.priority
            enabled = link.enabled
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var draft = Draft()
    @State private var editing = false
    @State private var issue: String?

    private var links: [WorksheetDataLink] {
        guard workspace.projectID == projectID else { return [] }
        return workspace.project?.workbook.sheets.first(where: { $0.id == sheetID })?.externalLinks ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Управление связями листа").font(.title2.bold())
            Text(title).foregroundStyle(.secondary)
            if editing {
                form($draft)
            } else {
                list
            }
            if let issue { Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(20)
        .frame(width: 620)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            if links.isEmpty {
                ContentUnavailableView("Нет связей", systemImage: "link")
                    .frame(height: 170)
            } else {
                List(links, selection: $selected) { link in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(link.source.path).lineLimit(1).truncationMode(.middle).help(link.source.path)
                        Text("C\(link.anchor) · \(link.range.isEmpty ? "Весь лист" : link.range) · \(status(link))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(link.id)
                }
                .frame(height: 175)
            }
            HStack {
                Button("Создать…") { issue = nil; draft = Draft(); editing = true }
                if let selected, let link = links.first(where: { $0.id == selected }) {
                    Button("Изменить…") { issue = nil; draft = Draft(link); editing = true }
                    Button(isRunning(link) ? "Приостановить" : "Запустить") {
                        do {
                            try workspace.setWorksheetLinkActive(!isRunning(link), id: link.id, sheetID: sheetID)
                            issue = nil
                        } catch { issue = error.localizedDescription }
                    }
                    Button("Удалить", role: .destructive) {
                        workspace.removeWorksheetLink(link.id, sheetID: sheetID)
                        self.selected = nil
                    }
                }
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func form(_ draft: Binding<Draft>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Form {
                LabeledContent("Источник") {
                    HStack {
                        Button("Выбрать файл…") {
                            if let url = ExternalDataSource.chooseFile() {
                                if draft.wrappedValue.source != url { draft.wrappedValue.sourceSheet = "" }
                                draft.wrappedValue.source = url
                            }
                        }
                        if let url = draft.wrappedValue.source {
                            Text(url.lastPathComponent).lineLimit(1).help(url.path)
                        }
                    }
                }
                TextField("Имя листа", text: draft.sourceSheet, prompt: Text("Первый лист"))
                    .accessibilityLabel("Имя листа источника")
                TextField("Диапазон", text: draft.range, prompt: Text("Весь лист или R2C1:R5C3"))
                    .accessibilityLabel("Диапазон источника")
                ExternalDataImportView.textFileHint(draft.wrappedValue.source)
                TextField("Начальный столбец", text: draft.anchor)
                    .accessibilityLabel("Начальный столбец")
                Picker("Метод", selection: draft.mode) {
                    Text("Заменить содержимое").tag(ExternalDataTransfer.Mode.replace)
                    Text("Дописать в конец").tag(ExternalDataTransfer.Mode.append)
                }
                Stepper("Приоритет \(draft.wrappedValue.priority)", value: draft.priority, in: 1...32)
                Toggle("Запустить после сохранения", isOn: draft.enabled)
            }
            HStack {
                Spacer()
                Button("Отмена") { issue = nil; editing = false }.keyboardShortcut(.cancelAction)
                Button("Сохранить связь") { save(draft.wrappedValue) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.wrappedValue.source == nil)
            }
        }
    }

    private func save(_ draft: Draft) {
        let column = draft.anchor.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let number = column.first == "C" ? String(column.dropFirst()) : column
        guard let source = draft.source, let anchor = Int(number), workspace.projectID == projectID else {
            issue = "Укажите файл и номер начального столбца."
            return
        }
        do {
            let link = WorksheetDataLink(id: draft.id, source: source, sourceSheet: draft.sourceSheet, range: draft.range,
                                         anchor: anchor, mode: draft.mode, priority: draft.priority, enabled: draft.enabled)
            try workspace.storeWorksheetLink(link, sheetID: sheetID)
            issue = nil
            selected = link.id
            editing = false
        } catch { issue = error.localizedDescription }
    }

    private func isRunning(_ link: WorksheetDataLink) -> Bool {
        workspace.worksheetLinkStates[WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)] != nil
    }

    private func status(_ link: WorksheetDataLink) -> String {
        if let state = workspace.worksheetLinkStates[WorksheetLinkAddress(sheetID: sheetID, linkID: link.id)] {
            return state.message
        }
        return link.enabled ? "Ожидает запуска" : "Приостановлена"
    }
}
