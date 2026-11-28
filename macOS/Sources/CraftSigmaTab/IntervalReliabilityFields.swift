import SigmaCore
import SwiftUI

struct IntervalReliabilityFields: View {
    struct Form: Sendable {
        struct Pair: Sendable {
            var start: String?
            var end: String?
            var frequency: String?
            var failureMode: String?
        }

        var rows = [Pair()]
        var group: String?
        var warranty = false
        var warrantyColumns: Set<String> = []
        var shipmentsInFirstRow = false
        var settings = ReliabilityDistributionIDFields.Form()

        func request(in sheet: Worksheet, includeFailureModes: Bool = false) throws -> ([IntervalReliability.Input], Column?, ReliabilityDistributionID.Options) {
            func column(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
            var options = try settings.configuredOptions()
            options.percentiles = Set([1.0, 5, 10, 50] + options.percentiles).sorted()
            let inputs: [IntervalReliability.Input]
            if warranty {
                let columns = sheet.columns.filter { warrantyColumns.contains($0.id) }
                inputs = [try IntervalReliability.warranty(columns, shipmentsInFirstRow: shipmentsInFirstRow)]
            } else {
                inputs = try rows.map { row in
                    guard let start = column(row.start), let end = column(row.end), start.id != end.id else {
                        throw SigmaError.invalid("Для каждой выборки выберите столбцы начала и конца.")
                    }
                    return .init(lower: start, upper: end, frequency: column(row.frequency),
                                 failureMode: includeFailureModes ? column(row.failureMode) : nil)
                }
            }
            let grouping = warranty || rows.count > 1 ? nil : column(group)
            return (inputs, grouping, options)
        }

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> ReliabilityDistributionID.Result {
            let (inputs, group, options) = try request(in: sheet)
            return try IntervalReliability.run(inputs, by: group, options: options, cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form
    var showModels = true
    var showFailureModes = false

    var body: some View {
        let numeric = sheet.columns.filter { $0.kind == .numeric }
        Picker("Формат данных", selection: $form.warranty) {
            Text("Начало и конец интервала").tag(false)
            Text("Гарантийные возвраты").tag(true)
        }
        if form.warranty {
            Picker("Количество отгрузок", selection: $form.shipmentsInFirstRow) {
                Text("В первом столбце").tag(false)
                Text("В первой строке").tag(true)
            }
            DisclosureGroup("Столбцы отгрузок и возвратов") {
                ForEach(numeric) { column in
                    Toggle(column.name, isOn: Binding(get: { form.warrantyColumns.contains(column.id) }, set: {
                        if $0 { form.warrantyColumns.insert(column.id) }
                        else { form.warrantyColumns.remove(column.id) }
                    }))
                }
            }
        } else {
            ForEach(form.rows.indices, id: \.self) { i in
                if form.rows.count > 1 { Text("Выборка \(i + 1)").font(.subheadline.weight(.semibold)) }
                picker("Начало", selection: $form.rows[i].start, columns: numeric)
                picker("Конец", selection: $form.rows[i].end, columns: numeric)
                picker("Частота", selection: $form.rows[i].frequency, columns: numeric, optional: true)
                if showFailureModes {
                    picker("Причина отказа", selection: $form.rows[i].failureMode,
                           columns: sheet.columns.filter { $0.kind != .dateSerial }, optional: true)
                }
                if i > 0 { Button("Удалить выборку") { form.rows.remove(at: i) } }
            }
            if form.rows.count < 50 { Button("Добавить выборку") { form.rows.append(.init()) } }
            if form.rows.count == 1 {
                picker("Разбить по группам", selection: $form.group,
                       columns: sheet.columns.filter { $0.kind != .dateSerial }, optional: true)
            }
            Text("Пропуск в начале означает левое цензурирование, пропуск в конце — правое. Одинаковые границы задают точный отказ.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if showModels {
            ReliabilityDistributionIDFields(sheet: sheet, form: $form.settings, intervalPositions: true).modelFields
        }
    }

    private func picker(_ title: String, selection: Binding<String?>, columns: [Column], optional: Bool = false) -> some View {
        Picker(title, selection: selection) {
            Text(optional ? "Нет" : "Выберите столбец").tag(String?.none)
            ForEach(columns) { Text($0.name).tag(Optional($0.id)) }
        }
    }
}
