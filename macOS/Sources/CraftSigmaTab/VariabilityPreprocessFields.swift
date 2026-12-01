import SigmaCore
import SwiftUI

struct VariabilityPreprocessFields: View {
    enum Mode: String, CaseIterable {
        case repeats = "REPEATS"
        case replicates = "REPLICATES"
        case define = "DEFINE"

        var title: String {
            switch self {
            case .repeats: "Повторы по строкам"
            case .replicates: "Повторные опыты по столбцам"
            case .define: "Готовые стандартные отклонения"
            }
        }
    }

    struct Form {
        var mode = Mode.repeats
        var responses = Set<String>()
        var covariates = Set<String>()
        var deviations = ""
        var counts = ""
        var means = ""

        func command(in sheet: Worksheet) throws -> String {
            let sources = sheet.columns.map(\.id).filter(responses.contains)
            guard sources.count >= (mode == .repeats ? 2 : 1) else {
                throw SigmaError.invalid(mode == .repeats ? "Выберите не менее двух столбцов повторных измерений."
                                                         : "Выберите хотя бы один столбец.")
            }
            func tokens(_ input: String, count: Int, definition: Bool = false) throws -> String {
                let entries = input.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                guard entries.count == count, entries.allSatisfy({ !$0.isEmpty && !$0.contains(where: \.isNewline) }) else {
                    throw SigmaError.invalid("Укажите \(count) значений для каждого поля хранения. Несколько значений разделите запятыми.")
                }
                return entries.map { entry in
                    let upper = entry.uppercased()
                    if upper.wholeMatch(of: #/C[0-9]+/#) != nil { return upper }
                    if definition, let value = Int(entry) { return String(value) }
                    if definition, upper.wholeMatch(of: #/K[0-9]+/#) != nil { return upper }
                    return "'" + entry.replacingOccurrences(of: "'", with: "''") + "'"
                }.joined(separator: " ")
            }
            let width = mode == .repeats ? 1 : sources.count
            let countColumns = try tokens(counts, count: width, definition: mode == .define)
            let response = sources.joined(separator: " ")
            var lines = ["VPREPROCESS"]
            if mode == .define {
                lines += ["  DEFINE \(response)", "    COUNT \(countColumns)"]
            } else {
                lines += ["  \(mode.rawValue)", "    RESPONSE \(response)",
                          "    STDEV \(try tokens(deviations, count: width))", "    COUNT \(countColumns)"]
                if mode == .repeats, !means.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lines.append("    RMEAN \(try tokens(means, count: 1))")
                }
                let adjusted = sheet.columns.map(\.id).filter(covariates.contains)
                if mode == .replicates, !adjusted.isEmpty {
                    lines.append("    COVARIATES \(adjusted.joined(separator: " "))")
                }
            }
            return lines.joined(separator: ";\n") + "."
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        Picker("Измерения", selection: $form.mode) {
            ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        DisclosureGroup(form.mode == .define ? "Столбцы стандартных отклонений" : "Столбцы измерений") {
            ForEach(numeric) { column in
                Toggle("\(column.id)  \(column.name)", isOn: member(column.id, in: $form.responses))
            }
        }
        if form.mode != .define {
            TextField("Сохранить стандартные отклонения в", text: $form.deviations)
        }
        TextField(form.mode == .define ? "Число повторов или столбец" : "Сохранить число повторов в", text: $form.counts)
        if form.mode == .repeats {
            TextField("Сохранить средние в (необязательно)", text: $form.means)
        } else if form.mode == .replicates {
            DisclosureGroup("Ковариаты") {
                ForEach(numeric.filter { !form.responses.contains($0.id) }) { column in
                    Toggle("\(column.id)  \(column.name)", isOn: member(column.id, in: $form.covariates))
                }
            }
        }
        if form.mode != .repeats, form.responses.count > 1 {
            Text("Укажите по одному значению для каждого отклика в порядке столбцов. Разделяйте значения запятыми.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var numeric: [Column] {
        let layout = sheet.factorialLayout
        let reserved = Set((layout?.factors ?? []) + [layout?.block, layout?.center, layout?.runOrder,
                                                    layout?.standardOrder].compactMap { $0 })
        return sheet.columns.filter { $0.kind == .numeric && !reserved.contains($0.id) }
    }

    private func member(_ id: String, in selection: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue.contains(id) }, set: { selected in
            if selected { selection.wrappedValue.insert(id) }
            else { selection.wrappedValue.remove(id) }
        })
    }
}
