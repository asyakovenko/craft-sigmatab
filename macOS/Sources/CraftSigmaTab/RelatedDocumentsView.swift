import AppKit
import SigmaCore
import SwiftUI

struct RelatedDocumentsView: View {
    typealias Document = Workbook.RelatedDocument

    let projectURL: URL?
    let save: ([Document]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var documents: [Document]
    @State private var selected: Int?
    @State private var kind: Document.Kind = .file
    @State private var path = ""
    @State private var name = ""
    @State private var error: String?

    init(documents: [Document], projectURL: URL?, save: @escaping ([Document]) -> Void) {
        _documents = State(initialValue: documents)
        self.projectURL = projectURL
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Связанные документы").font(.title2.weight(.semibold))
            List(selection: $selected) {
                ForEach(documents.indices, id: \.self) { index in
                    let document = documents[index]
                    Label(document.description.isEmpty ? document.path : document.description,
                          systemImage: document.kind == .file ? "doc" : "link")
                        .tag(index)
                        .help(document.path)
                }
            }
            .frame(minHeight: 125)
            .accessibilityLabel("Список связанных документов")
            .onChange(of: selected) {
                guard let selected, documents.indices.contains(selected) else { return }
                let document = documents[selected]
                kind = document.kind
                path = document.path
                name = document.description
                error = nil
            }
            HStack {
                Button("Открыть", action: openLink).disabled(selected == nil)
                Button("Удалить", role: .destructive) {
                    guard let selected else { return }
                    documents.remove(at: selected)
                    clearEntry()
                }.disabled(selected == nil)
                Spacer()
                Button("Новая ссылка", action: clearEntry)
            }
            Divider()
            Picker("Тип ссылки", selection: $kind) {
                Text("Файл").tag(Document.Kind.file)
                Text("Веб-страница").tag(Document.Kind.address)
            }
            .pickerStyle(.segmented)
            HStack {
                TextField(kind == .file ? "Путь к файлу" : "Веб-адрес", text: $path)
                    .accessibilityIdentifier("related-document-path")
                if kind == .file {
                    Button("Выбрать файл…", action: chooseFile)
                }
            }
            TextField("Название", text: $name).accessibilityIdentifier("related-document-name")
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Button(selected == nil ? "Добавить ссылку" : "Обновить ссылку") { _ = applyEntry() }
                    .disabled(path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }
                Button("Готово") {
                    if !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !applyEntry() { return }
                    save(documents)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func clearEntry() {
        selected = nil
        kind = .file
        path = ""
        name = ""
        error = nil
    }

    private func applyEntry() -> Bool {
        let document = Document(kind: kind, path: path.trimmingCharacters(in: .whitespacesAndNewlines),
                                description: name.trimmingCharacters(in: .whitespacesAndNewlines))
        if kind == .address, document.destination(relativeTo: projectURL) == nil {
            error = "Введите полный адрес сайта, начиная с https:// или http://."
            return false
        }
        if let selected {
            documents[selected] = document
        } else {
            documents.append(document)
        }
        clearEntry()
        return true
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            path = url.path
            if name.isEmpty { name = url.lastPathComponent }
        }
    }

    private func openLink() {
        guard let selected else { return }
        guard let url = documents[selected].destination(relativeTo: projectURL),
              (!url.isFileURL || FileManager.default.fileExists(atPath: url.path)),
              NSWorkspace.shared.open(url) else {
            error = "Не удалось открыть ссылку. Проверьте путь или веб-адрес."
            return
        }
        error = nil
    }
}
