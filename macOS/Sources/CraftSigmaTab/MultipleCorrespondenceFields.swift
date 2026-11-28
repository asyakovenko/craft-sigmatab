import SigmaCore
import SwiftUI

struct MultipleCorrespondenceForm: Sendable {
    var encoded = false
    var columns = Set<String>()
    var names: String?
    var supplementary = Set<String>()
    var supplementaryNames: String?
    var components = ""
    var axes = ""
    var display: MultipleCorrespondence.Display = {
        var options = MultipleCorrespondence.Display()
        options.columnPlot = true
        return options
    }()

    func run(in sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        let available = encoded ? sheet.columns.filter { $0.kind == .numeric } : sheet.columns
        let main = available.filter { columns.contains($0.id) }
        let extra = available.filter { supplementary.contains($0.id) && !columns.contains($0.id) }
        func label(_ id: String?) -> Column? { sheet.columns.first { $0.id == id && $0.kind == .text } }
        let entered = components.trimmingCharacters(in: .whitespaces)
        let count = Int(entered)
        guard entered.isEmpty || count != nil else { throw SigmaError.invalid("Число компонент должно быть целым.") }
        let pairs = axes.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" })
        let indexes = pairs.compactMap { Int($0) }
        guard indexes.count == pairs.count, indexes.count.isMultiple(of: 2) else {
            throw SigmaError.invalid("Укажите пары целых номеров осей в порядке Y и X.")
        }
        var output = display
        output.axes = stride(from: 0, to: indexes.count, by: 2).map { .init(x: indexes[$0 + 1], y: indexes[$0]) }
        let result = try MultipleCorrespondence.fit(main, encoded: encoded, names: label(names), components: count,
                                                    supplementary: extra, supplementaryNames: extra.isEmpty ? nil : label(supplementaryNames),
                                                    display: output, cancellation: cancellation)
        return result.report(in: sheet, inputs: main.map(\.name))
    }
}

struct MultipleCorrespondenceFields: View {
    let sheet: Worksheet
    @Binding var form: MultipleCorrespondenceForm

    private var available: [Column] { form.encoded ? sheet.columns.filter { $0.kind == .numeric } : sheet.columns }

    var body: some View {
        Group {
            Picker("Данные", selection: $form.encoded) {
                Text("Категориальные столбцы").tag(false)
                Text("Индикаторные столбцы 0/1").tag(true)
            }
            choices("Основные переменные", columns: available, selection: $form.columns)
            names("Метки категорий", id: $form.names)
            TextField("Число компонент", text: $form.components, prompt: Text("Авто"))
            DisclosureGroup("Дополнительные категории") {
                choices("Дополнительные переменные", columns: available.filter { !form.columns.contains($0.id) },
                        selection: $form.supplementary)
                names("Метки дополнительных категорий", id: $form.supplementaryNames)
            }
            DisclosureGroup("Результаты") {
                Toggle("Индикаторная таблица", isOn: $form.display.indicatorTable)
                Toggle("Таблица Бёрта", isOn: $form.display.burtTable)
                Toggle("Карта категорий", isOn: $form.display.columnPlot)
                if form.display.columnPlot {
                    Toggle("Показывать дополнительные категории", isOn: $form.display.showSupplementary)
                    TextField("Пары осей Y и X", text: $form.axes, prompt: Text("2 1"))
                }
            }
        }
    }

    private func names(_ title: String, id: Binding<String?>) -> some View {
        Picker(title, selection: id) {
            Text("По умолчанию").tag(String?.none)
            ForEach(sheet.columns.filter { $0.kind == .text }) { Text("\($0.id)  \($0.name)").tag(Optional($0.id)) }
        }
    }

    private func choices(_ title: String, columns: [Column], selection: Binding<Set<String>>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.medium))
            ForEach(columns) { column in
                Toggle("\(column.id)  \(column.name)", isOn: Binding(
                    get: { selection.wrappedValue.contains(column.id) },
                    set: { enabled in
                        if enabled { selection.wrappedValue.insert(column.id) }
                        else { selection.wrappedValue.remove(column.id) }
                    }))
            }
        }
    }
}
