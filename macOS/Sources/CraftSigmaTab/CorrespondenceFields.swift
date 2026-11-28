import SigmaCore
import SwiftUI

struct CorrespondenceForm: Sendable {
    var contingency = false
    var frequencies = Set<String>()
    var row: String?
    var rowCross: String?
    var column: String?
    var columnCross: String?
    var rowNames: String?
    var columnNames: String?
    var supplementaryRows = Set<String>()
    var supplementaryColumns = Set<String>()
    var supplementaryRowNames: String?
    var supplementaryColumnNames: String?
    var components = ""
    var axes = ""
    var display = CorrespondenceAnalysis.Display()

    func run(in sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
        typealias Analysis = CorrespondenceAnalysis
        func get(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
        func chosen(_ ids: Set<String>) -> [Column] { sheet.columns.filter { ids.contains($0.id) } }
        let table: Analysis.Table
        let inputs: [Column]
        if contingency {
            inputs = chosen(frequencies)
            table = try .contingency(inputs, rowNames: get(rowNames), columnNames: get(columnNames))
        } else {
            guard let row = get(row), let column = get(column) else {
                throw SigmaError.invalid("Выберите категории строк и столбцов.")
            }
            let rows = [row] + [get(rowCross)].compactMap { $0 }
            let columns = [column] + [get(columnCross)].compactMap { $0 }
            inputs = rows + columns
            table = try .categories(rows: rows, columns: columns, rowNames: get(rowNames), columnNames: get(columnNames),
                                    cancellation: cancellation)
        }
        let countText = components.trimmingCharacters(in: .whitespaces)
        let count = Int(countText)
        guard countText.isEmpty || count != nil else { throw SigmaError.invalid("Число компонент должно быть целым.") }

        var presentation = display
        let axesText = axes.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" })
        let numbers = axesText.compactMap { Int($0) }
        guard numbers.count == axesText.count, numbers.count.isMultiple(of: 2) else {
            throw SigmaError.invalid("Введите пары целых номеров осей в порядке Y и X.")
        }
        presentation.axes = stride(from: 0, to: numbers.count, by: 2).map { .init(x: numbers[$0 + 1], y: numbers[$0]) }
        let rows = try Analysis.Supplement.read(chosen(supplementaryRows),
                                                names: supplementaryRows.isEmpty ? nil : get(supplementaryRowNames),
                                                count: table.columnNames.count)
        let columns = try Analysis.Supplement.read(chosen(supplementaryColumns),
                                                   names: supplementaryColumns.isEmpty ? nil : get(supplementaryColumnNames),
                                                   count: table.rowNames.count)
        let result = try Analysis.fit(table, components: count, supplementaryRows: rows, supplementaryColumns: columns,
                                      display: presentation, cancellation: cancellation)
        return result.report(in: sheet, inputs: inputs.map(\.name))
    }
}

struct CorrespondenceFields: View {
    let sheet: Worksheet
    @Binding var form: CorrespondenceForm

    private var numeric: [Column] { sheet.columns.filter { $0.kind == .numeric } }
    private var text: [Column] { sheet.columns.filter { $0.kind == .text } }

    var body: some View {
        Group {
            Picker("Данные", selection: $form.contingency) {
                Text("Категориальные столбцы").tag(false)
                Text("Таблица сопряжённости").tag(true)
            }
            if form.contingency {
                choices("Столбцы частот", selection: $form.frequencies)
            } else {
                picker("Категории строк", columns: sheet.columns, id: $form.row, empty: "Выберите столбец")
                picker("Перекрёстная категория строк", columns: sheet.columns, id: $form.rowCross)
                picker("Категории столбцов", columns: sheet.columns, id: $form.column, empty: "Выберите столбец")
                picker("Перекрёстная категория столбцов", columns: sheet.columns, id: $form.columnCross)
            }
            picker("Метки строк", columns: text, id: $form.rowNames)
            picker("Метки столбцов", columns: text, id: $form.columnNames)
            TextField("Число компонент", text: $form.components, prompt: Text("Авто"))
            DisclosureGroup("Дополнительные профили") {
                choices("Дополнительные строки", selection: $form.supplementaryRows)
                if !form.supplementaryRows.isEmpty {
                    picker("Метки дополнительных строк", columns: text, id: $form.supplementaryRowNames)
                }
                choices("Дополнительные столбцы", selection: $form.supplementaryColumns)
                if !form.supplementaryColumns.isEmpty {
                    picker("Метки дополнительных столбцов", columns: text, id: $form.supplementaryColumnNames)
                }
            }
            DisclosureGroup("Таблицы") {
                ForEach(CorrespondenceAnalysis.TableKind.allCases) { kind in
                    Toggle(kind.rawValue, isOn: choice(kind, selection: $form.display.tables))
                }
            }
            DisclosureGroup("Карты соответствий") {
                ForEach(CorrespondenceAnalysis.Map.allCases) { map in
                    Toggle(map.rawValue, isOn: choice(map, selection: $form.display.maps))
                }
                Toggle("Показывать дополнительные профили", isOn: $form.display.showSupplementary)
                TextField("Пары осей Y и X", text: $form.axes, prompt: Text("2 1"))
            }
        }
    }

    private func choices(_ title: String, selection: Binding<Set<String>>) -> some View {
        DisclosureGroup(title) {
            ForEach(numeric) { column in
                Toggle("\(column.id)  \(column.name)", isOn: Binding(
                    get: { selection.wrappedValue.contains(column.id) },
                    set: { enabled in
                        if enabled { selection.wrappedValue.insert(column.id) }
                        else { selection.wrappedValue.remove(column.id) }
                    }))
            }
        }
    }

    private func picker(_ title: String, columns: [Column], id: Binding<String?>, empty: String = "По умолчанию") -> some View {
        Picker(title, selection: id) {
            Text(empty).tag(String?.none)
            ForEach(columns) { column in Text("\(column.id)  \(column.name)").tag(Optional(column.id)) }
        }
    }

    private func choice<T: Equatable>(_ element: T, selection: Binding<[T]>) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue.contains(element) },
                set: { enabled in
                    if enabled { selection.wrappedValue.append(element) }
                    else { selection.wrappedValue.removeAll { $0 == element } }
                })
    }
}
