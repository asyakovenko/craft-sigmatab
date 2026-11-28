import SigmaCore
import SwiftUI

struct GageWorksheetFields: View {
    enum Standards: String, CaseIterable, Identifiable, Sendable {
        case unknown = "Без эталонов"
        case numbers = "Числа"
        case text = "Текст"
        case column = "Из столбца"
        var id: Self { self }
    }

    struct Form: Sendable {
        var partCount = "10", operatorCount = "3", replicates = "2"
        var partNames = "", operatorNames = ""
        var partColumn: String?, operatorColumn: String?
        var standards = Standards.unknown
        var standardColumn: String?
        var standardValues = "", reference = ""
        var numericRatings = false
        var order = GageWorksheet.Order.within
        var base = "", storeStandardOrder = false

        func plan(study: GageWorksheet.Study, in sheet: Worksheet) throws -> GageWorksheet.Plan {
            var options = GageWorksheet.Options()
            options.study = study
            options.partNames = try identifiers(partNames, id: partColumn, in: sheet)
            options.operatorNames = try identifiers(operatorNames, id: operatorColumn, in: sheet)
            options.partCount = try partColumn.flatMap { _ in options.partNames?.count } ?? integer(partCount, "Детали или образцы")
            options.operatorCount = try operatorColumn.flatMap { _ in options.operatorNames?.count } ?? integer(operatorCount, "Операторы или эксперты")
            options.replicateCount = try integer(replicates, "Повторения")
            options.order = order
            options.storeStandardOrder = storeStandardOrder
            if order != .standard {
                options.base = try decimal(base, "База генератора", optional: true)
                if options.base.map({ $0 <= 0 || $0.rounded(.towardZero) != $0 }) == true {
                    throw SigmaError.invalid("Укажите положительное целое число для базы генератора.")
                }
            }
            if study == .attribute {
                options.numericRatings = numericRatings
                switch standards {
                case .unknown: break
                case .numbers:
                    options.standards = try lines(standardValues).map {
                        guard let number = try decimal($0, "Числовые эталоны") else { throw emptyStandard }
                        return .number(number)
                    }
                case .text:
                    options.standards = lines(standardValues).map(Cell.text)
                case .column:
                    guard let column = sheet.columns.first(where: { $0.id == standardColumn }) else { throw emptyStandard }
                    options.standards = try GageWorksheet.sourceValues(column)
                    options.standardLevels = column.levelOrder
                }
                let value = reference.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty, let expected = options.standards {
                    if expected.first?.number != nil {
                        options.reference = try decimal(value, "Опорная категория").map(Cell.number)
                    } else {
                        options.reference = .text(value)
                    }
                }
            }
            return try GageWorksheet.make(options)
        }

        private var emptyStandard: SigmaError { .invalid("Укажите эталон для каждого образца.") }

        private func identifiers(_ names: String, id: String?, in sheet: Worksheet) throws -> [String]? {
            if let id {
                guard let column = sheet.columns.first(where: { $0.id == id }) else {
                    throw SigmaError.invalid("Указанный столбец идентификаторов отсутствует.")
                }
                return try GageWorksheet.sourceValues(column).map(GageWorksheet.identifier)
            }
            let values = lines(names)
            return values.isEmpty ? nil : values
        }

        private func integer(_ raw: String, _ field: String) throws -> Int {
            guard let value = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw SigmaError.invalid("Укажите целое число в поле «\(field)».")
            }
            return value
        }

        private func decimal(_ raw: String, _ field: String, optional: Bool = false) throws -> Double? {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            if optional && value.isEmpty { return nil }
            guard let number = Double(value), number.isFinite else {
                throw SigmaError.invalid("Проверьте число в поле «\(field)».")
            }
            return number
        }

        private func lines(_ text: String) -> [String] {
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }

    @Binding var form: Form
    let study: GageWorksheet.Study
    let columns: [Column]
    private var isAttribute: Bool { study == .attribute }

    var body: some View {
        labeledField(isAttribute ? "Число образцов" : "Число деталей", text: $form.partCount)
            .disabled(form.partColumn != nil)
        labeledField(isAttribute ? "Число экспертов" : "Число операторов", text: $form.operatorCount)
            .disabled(form.operatorColumn != nil)
        labeledField("Число повторений", text: $form.replicates)
        DisclosureGroup("Идентификаторы") {
            columnPicker(isAttribute ? "Образцы" : "Детали", selection: $form.partColumn, empty: "Ввести или пронумеровать")
            if form.partColumn == nil {
                multiline(isAttribute ? "Имена образцов" : "Имена деталей", text: $form.partNames)
            }
            columnPicker(isAttribute ? "Эксперты" : "Операторы", selection: $form.operatorColumn, empty: "Ввести или пронумеровать")
            if form.operatorColumn == nil {
                multiline(isAttribute ? "Имена экспертов" : "Имена операторов", text: $form.operatorNames)
            }
        }
        if isAttribute {
            Picker("Эталоны", selection: $form.standards) {
                ForEach(Standards.allCases) { Text($0.rawValue).tag($0) }
            }
            switch form.standards {
            case .unknown:
                Toggle("Числовые оценки", isOn: $form.numericRatings)
            case .numbers, .text:
                multiline("Эталоны в порядке образцов", text: $form.standardValues)
            case .column:
                columnPicker("Столбец эталонов", selection: $form.standardColumn, empty: "Выберите столбец")
            }
            if form.standards != .unknown {
                labeledField("Опорная категория", text: $form.reference, prompt: Text("Для двоичных оценок"))
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("Порядок испытаний").font(.callout).accessibilityHidden(true)
            Picker("Порядок испытаний", selection: $form.order) {
                ForEach(GageWorksheet.Order.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .accessibilityLabel("Порядок испытаний")
            .help(form.order.title)
        }
        if form.order != .standard {
            labeledField("База генератора", text: $form.base, prompt: Text("Случайная"))
        }
        Toggle("Сохранить стандартный порядок", isOn: $form.storeStandardOrder)
    }

    private func labeledField(_ label: String, text: Binding<String>, prompt: Text? = nil) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.callout).accessibilityHidden(true)
            Spacer(minLength: 0)
            TextField(label, text: text, prompt: prompt)
                .labelsHidden()
                .frame(width: 115)
                .accessibilityLabel(label)
        }
    }

    private func columnPicker(_ label: String, selection: Binding<String?>, empty: String) -> some View {
        Picker(label, selection: selection) {
            Text(empty).tag(String?.none)
            ForEach(columns.filter { $0.kind != .dateSerial }) { column in
                Text("\(column.id)  \(column.name)").tag(Optional(column.id))
            }
        }
    }

    private func multiline(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout)
            TextEditor(text: text)
                .font(.callout)
                .frame(minHeight: 48, idealHeight: 62, maxHeight: 84)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary))
                .accessibilityLabel(label)
            Text("Одно значение на строку").font(.caption).foregroundStyle(.secondary)
        }
    }
}
