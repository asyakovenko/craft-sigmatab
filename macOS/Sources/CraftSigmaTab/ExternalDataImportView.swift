import SigmaCore
import SwiftUI

struct ExternalDataImportView: View {
    let worksheet: String
    let options: DelimitedWorkbook.Options
    let transfer: ([Column], Int, ExternalDataTransfer.Mode) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var source: ExternalDataSource?
    @State private var sourceURL: URL?
    @State private var sheetID = 0
    @State private var item = ""
    @State private var anchor = "C1"
    @State private var mode = ExternalDataTransfer.Mode.replace
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Получить внешние данные").font(.title2.bold())
            Text("Лист назначения: \(worksheet)").foregroundStyle(.secondary)
            Form {
                LabeledContent("Источник") {
                    HStack {
                        Button("Выбрать файл…", action: chooseSource)
                        if let sourceURL { Text(sourceURL.lastPathComponent).lineLimit(1) }
                    }
                }
                if let source {
                    Picker("Лист источника", selection: $sheetID) {
                        ForEach(source.sheets) { Text($0.name).tag($0.id) }
                    }
                    TextField("Диапазон", text: $item, prompt: Text("Весь лист или R2C1:R5C3"))
                        .accessibilityLabel("Диапазон источника")
                    ExternalDataImportView.textFileHint(sourceURL)
                    TextField("Начальный столбец", text: $anchor)
                        .accessibilityLabel("Начальный столбец")
                    Picker("Метод", selection: $mode) {
                        Text("Заменить содержимое").tag(ExternalDataTransfer.Mode.replace)
                        Text("Дописать в конец").tag(ExternalDataTransfer.Mode.append)
                    }
                }
            }
            .disabled(busy)

            if let issue { Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                Button("Перенести", action: importRange)
                    .keyboardShortcut(.defaultAction)
                    .disabled(source == nil || busy)
            }
        }
        .padding(20)
        .frame(width: 500)
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder
    static func textFileHint(_ sourceURL: URL?) -> some View {
        if let sourceURL, ExternalDataSource.textExtensions.contains(sourceURL.pathExtension.lowercased()) {
            Text("Первая строка файла входит в данные. Тип столбца определяется по всем строкам. Из-за заголовка числа могут перенестись как текст.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chooseSource() {
        if let url = ExternalDataSource.chooseFile() { load(url) }
    }

    private func load(_ url: URL) {
        busy = true
        source = nil
        sourceURL = url
        issue = nil
        let options = options
        Task {
            defer { busy = false }
            do {
                let selected = try await Workspace.readProjectInBackground {
                    try ExternalDataSource.read(url, options: options)
                }
                guard let first = selected.sheets.first else { throw SigmaError.invalid("В источнике нет листов.") }
                sheetID = first.id
                source = selected
            } catch { issue = error.localizedDescription }
        }
    }

    private func importRange() {
        guard let source else { return }
        let column = anchor.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let number = column.first == "C" ? String(column.dropFirst()) : column
        guard let anchor = Int(number), (1...2_048).contains(anchor) else {
            issue = "Введите номер начального столбца, например C2."
            return
        }
        let item = item
        let sheetID = sheetID
        let mode = mode
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                let columns = try await Task.detached(priority: .userInitiated) {
                    try source.columns(sheetID: sheetID, item: item)
                }.value
                try transfer(columns, anchor, mode)
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }
}
