import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ExternalDataImportView: View {
    let worksheet: String
    let options: DelimitedWorkbook.Options
    let transfer: ([Column], Int, ExternalDataTransfer.Mode) throws -> Void

    private struct Sheet: Identifiable {
        let id: Int
        let name: String
    }

    private enum Source: Sendable {
        case excel(ExcelWorkbook)
        case workbook(Workbook)

        var sheets: [Sheet] {
            switch self {
            case .excel(let file): file.sheets.map { Sheet(id: $0.id, name: $0.name) }
            case .workbook(let file): file.sheets.map { Sheet(id: $0.id, name: $0.name) }
            }
        }

        func columns(sheetID: Int, item: String) throws -> [Column] {
            switch self {
            case .excel(let file):
                return try ExternalDataTransfer.columns(in: file, sheetID: sheetID, item: item)
            case .workbook(let file):
                guard let sheet = file.sheets.first(where: { $0.id == sheetID }) else {
                    throw SigmaError.invalid("Лист источника отсутствует.")
                }
                return try ExternalDataTransfer.columns(in: sheet, item: item)
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var source: Source?
    @State private var fileName = ""
    @State private var sheetID = 0
    @State private var item = ""
    @State private var anchor = "C1"
    @State private var mode = ExternalDataTransfer.Mode.replace
    @State private var busy = false
    @State private var issue: String?

    private static let types = ["xlsx", "mwx", "mtw", "mpx", "mpj", "sigmatab", "csv", "tsv", "txt", "dat"]
        .compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Получить внешние данные").font(.title2.bold())
            Text("Лист назначения: \(worksheet)").foregroundStyle(.secondary)
            Form {
                LabeledContent("Источник") {
                    HStack {
                        Button("Выбрать файл…", action: chooseSource)
                        if !fileName.isEmpty { Text(fileName).lineLimit(1) }
                    }
                }
                if let source {
                    Picker("Лист источника", selection: $sheetID) {
                        ForEach(source.sheets) { Text($0.name).tag($0.id) }
                    }
                    TextField("Диапазон", text: $item, prompt: Text("Весь лист или R2C1:R5C3"))
                        .accessibilityLabel("Диапазон источника")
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

    private func chooseSource() {
        let panel = NSOpenPanel()
        panel.title = "Выбрать источник внешних данных"
        panel.allowedContentTypes = Self.types
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    private func load(_ url: URL) {
        busy = true
        source = nil
        fileName = url.lastPathComponent
        issue = nil
        let options = options
        Task {
            defer { busy = false }
            do {
                let selected: Source = try await Workspace.readProjectInBackground {
                    try RepositoryFile.read(url, coordinated: true) { file in
                        let name = file.deletingPathExtension().lastPathComponent
                        let suffix = file.pathExtension.lowercased()
                        switch suffix {
                        case "xlsx":
                            return .excel(try ExcelWorkbook(data: WorkbookReading.fileData(file), name: name))
                        case "csv", "tsv", "txt", "dat":
                            var text = options
                            text.hasHeaders = false
                            text.skipBlankRows = false
                            text.padShortRows = true
                            return .workbook(try DelimitedWorkbook.read(WorkbookReading.fileData(file), name: name,
                                                                        tabSeparated: suffix == "tsv", options: text))
                        case "sigmatab":
                            return .workbook(try WorkbookReading.openProject(file).workbook)
                        default:
                            return .workbook(try WorkbookReading.read(file))
                        }
                    }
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
