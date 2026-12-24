import SigmaCore
import SwiftUI

struct ExcelImportDialog: View {
    @Environment(\.dismiss) private var dismiss
    @State private var options: [ExcelWorkbook.Selection]
    @State private var importing = false
    @State private var error: String?
    let workbook: ExcelWorkbook
    let onImport: (Workbook) -> Void

    init(workbook: ExcelWorkbook, hasHeaders: Bool? = nil, onImport: @escaping (Workbook) -> Void) {
        self.workbook = workbook
        self.onImport = onImport
        _options = State(initialValue: workbook.sheets.map { sheet in
            var selection = ExcelWorkbook.Selection(sheet)
            if let hasHeaders { selection.hasHeaders = hasHeaders }
            return selection
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Импорт Excel").font(.title2.bold())
                Text(workbook.name).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach($options) { $option in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Toggle(option.name, isOn: $option.imported)
                                    .accessibilityLabel("Импортировать лист \(option.name)")
                                Spacer()
                                if option.lastRow > 0 {
                                    Text("Строк: \(option.lastRow) · Столбцов: \(option.columnCount)")
                                } else {
                                    Text("Пустой лист")
                                }
                            }
                            if option.lastRow > 0 {
                                HStack(spacing: 20) {
                                    HStack {
                                        Text("Первая строка")
                                        TextField("Первая строка", value: $option.firstRow, format: .number.grouping(.never))
                                            .labelsHidden().frame(width: 58)
                                            .accessibilityLabel("Первая строка листа \(option.name)")
                                    }
                                    Toggle("Строка содержит заголовки", isOn: $option.hasHeaders)
                                        .accessibilityLabel("Заголовки листа \(option.name)")
                                }
                                .disabled(!option.imported)
                                .padding(.leading, 19)
                                DisclosureGroup("Столбцы") {
                                    LazyVStack(alignment: .leading) {
                                        ForEach(1...max(1, option.columnCount), id: \.self) { index in
                                            column(index, option: $option)
                                        }
                                    }
                                    .padding(.top, 5)
                                }
                                .disabled(!option.imported)
                                .padding(.leading, 19)
                            }
                        }
                        .padding(.vertical, 9)
                        Divider()
                    }
                }
                .padding(.trailing, 8)
            }
            .frame(maxHeight: 360)
            .disabled(importing)
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if importing { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отменить") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(importing)
                Button("Импортировать", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(importing || !options.contains(where: \.imported))
            }
        }
        .padding(22)
        .frame(width: 550)
    }

    private func column(_ index: Int, option: Binding<ExcelWorkbook.Selection>) -> some View {
        let selection = option.wrappedValue
        let number = "C\(index)"
        let source = selection.hasHeaders
            ? workbook.columnName(sheetID: selection.id, row: selection.firstRow, column: index) : nil
        let title = source.map { number + " · " + $0 } ?? number
        return HStack {
            Toggle(title, isOn: Binding(
                get: { !option.wrappedValue.omittedColumns.contains(index) },
                set: { included in
                    if included { option.wrappedValue.omittedColumns.remove(index) }
                    else { option.wrappedValue.omittedColumns.insert(index) }
                }
            ))
            .lineLimit(1)
            Spacer()
            Picker("Тип столбца \(number)", selection: Binding(
                get: { option.wrappedValue.columnTypes[index] },
                set: { option.wrappedValue.columnTypes[index] = $0 }
            )) {
                Text("Автоматически").tag(nil as Column.Kind?)
                Text("Числа").tag(Column.Kind.numeric as Column.Kind?)
                Text("Текст").tag(Column.Kind.text as Column.Kind?)
                Text("Дата и время").tag(Column.Kind.dateSerial as Column.Kind?)
            }
            .labelsHidden()
            .frame(width: 150)
            .disabled(selection.omittedColumns.contains(index))
        }
    }

    private func run() {
        importing = true
        error = nil
        let requested = options
        Task {
            do {
                let imported = try await Task.detached(priority: .userInitiated) {
                    try workbook.workbook(requested)
                }.value
                onImport(imported)
            } catch {
                self.error = error.localizedDescription
                importing = false
            }
        }
    }
}
