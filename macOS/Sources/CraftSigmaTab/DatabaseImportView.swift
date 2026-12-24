import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct DatabaseImportView: View {
    let worksheet: String
    let deliver: ([Column]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sources: [String] = []
    @State private var source = ""
    @State private var file: URL?
    @State private var choosesFile = false
    @State private var user = ""
    @State private var password = ""
    @State private var database: ODBCImport?
    @State private var tables: [ODBCImport.Table] = []
    @State private var table: ODBCImport.Table?
    @State private var fields: [String] = []
    @State private var selected: [String] = []
    @State private var condition = ""
    @State private var issue: String?
    @State private var busy = false
    @State private var operation: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Импорт из базы данных").font(.title2.bold())
                Text(worksheet).foregroundStyle(.secondary)
            }

            if database == nil { connectionFields } else { queryFields }

            if let issue {
                Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") {
                    operation?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                if database == nil {
                    Button("Подключиться", action: connect)
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy || (source.trimmingCharacters(in: .whitespaces).isEmpty && file == nil))
                } else {
                    Button("Импортировать", action: read)
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy || table == nil || selected.isEmpty)
                }
            }
        }
        .padding(22)
        .frame(width: 565)
        .fileImporter(isPresented: $choosesFile, allowedContentTypes: [UTType(filenameExtension: "dsn") ?? .data]) {
            do { file = try $0.get() }
            catch { issue = error.localizedDescription }
        }
        .task {
            do {
                sources = try await Task.detached { try ODBCImport.sources() }.value
                if source.isEmpty { source = sources.first ?? "" }
            } catch { issue = error.localizedDescription }
        }
        .onChange(of: table) { _, value in
            fields = []
            selected = []
            if let value, let database {
                perform { fields = try await database.fields(in: value) }
            }
        }
        .onDisappear { operation?.cancel() }
    }

    private var connectionFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Имя источника (DSN)", text: $source)
                    .disabled(file != nil)
                if !sources.isEmpty {
                    Menu("Источники") {
                        ForEach(sources, id: \.self) { name in
                            Button(name) { source = name; file = nil }
                        }
                    }
                    .fixedSize()
                }
            }
            HStack {
                Button("Открыть файл DSN…") { choosesFile = true }
                if let file {
                    Text(file.lastPathComponent).lineLimit(1)
                    Button("Убрать файл") { self.file = nil }
                }
            }
            TextField("Имя пользователя", text: $user)
            SecureField("Пароль", text: $password)
        }
        .disabled(busy)
    }

    private var queryFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Таблица", selection: $table) {
                    Text("Выберите таблицу").tag(Optional<ODBCImport.Table>.none)
                    ForEach(tables, id: \.self) { item in
                        Text(item.title).tag(Optional(item))
                    }
                }
                Spacer()
                Button("Другой источник") {
                    table = nil
                    database = nil
                    tables = []
                    issue = nil
                }
            }
            if !fields.isEmpty {
                HStack {
                    Text("Поля").font(.headline)
                    Spacer()
                    Button("Выбрать все") { selected = fields }
                    Button("Снять выбор") { selected = [] }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(fields, id: \.self) { field in
                            Toggle(field, isOn: Binding(get: { selected.contains(field) }, set: { include in
                                if include { selected.append(field) }
                                else { selected.removeAll { $0 == field } }
                            }))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .frame(height: 135)
                .border(.quaternary)
                TextField("Условие WHERE", text: $condition)
                Text("Поля добавятся справа в порядке выбора. Из каждого текстового значения будут загружены первые 80 символов.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(busy)
    }

    private func connect() {
        let input = file.map(ODBCImport.Source.file) ?? .named(source.trimmingCharacters(in: .whitespaces))
        let credentials = (user, password)
        password = ""
        perform {
            let database = try await Task.detached(priority: .userInitiated) {
                try ODBCImport(source: input, user: credentials.0, password: credentials.1)
            }.value
            let available = try await database.tables()
            try Task.checkCancellation()
            self.database = database
            tables = available
            table = available.first
            if available.isEmpty { issue = "В источнике нет доступных таблиц." }
        }
    }

    private func read() {
        guard let database, let table else { return }
        perform {
            let columns = try await database.read(table: table, fields: selected, condition: condition)
            try Task.checkCancellation()
            deliver(columns)
            dismiss()
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        issue = nil
        busy = true
        operation = Task {
            defer { busy = false }
            do { try await action() }
            catch is CancellationError {}
            catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}
