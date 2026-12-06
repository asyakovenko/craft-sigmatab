import SwiftUI

struct TreeNetTuningDialog: View {
    let allowsSubsample: Bool
    let submit: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rates = ""
    @State private var fractions = ""
    @State private var sizes = ""
    @State private var counts = ""
    @State private var trees = ""
    @State private var depth = false
    @State private var fullCombinations = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Подбор гиперпараметров TreeNet").font(.headline)
            Text("Введите значения через пробел. Пустые поля сохраняют параметры текущей модели.")
                .foregroundStyle(.secondary)
            Form {
                TextField("Темп обучения", text: $rates)
                TextField("Доля подвыборки", text: $fractions).disabled(!allowsSubsample)
                Picker("Ограничение роста дерева", selection: $depth) {
                    Text("Конечные узлы").tag(false)
                    Text("Глубина").tag(true)
                }
                TextField(depth ? "Максимальная глубина" : "Максимум конечных узлов", text: $sizes)
                TextField("Число предикторов на разбиение", text: $counts)
                TextField("Максимум деревьев", text: $trees)
                Toggle("Проверять все комбинации", isOn: $fullCombinations)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сравнить модели") {
                    guard let clauses, !clauses.isEmpty else { return }
                    dismiss()
                    submit(clauses)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(clauses?.isEmpty != false)
            }
        }
        .padding(20)
        .frame(width: 510)
    }

    private var clauses: [String]? {
        var result: [String] = []
        for (key, text) in [("LRATE", rates), ("SUBSAMPLE", allowsSubsample ? fractions : ""), (depth ? "MAXTDEPTH" : "MAXNODE", sizes),
                            ("NPRED", counts), ("NTREE", trees)] {
            let values = text.split(whereSeparator: \.isWhitespace).map { $0.replacingOccurrences(of: ",", with: ".") }
            if values.isEmpty { continue }
            guard values.allSatisfy({ Double($0)?.isFinite == true }) else { return nil }
            result.append(key + " " + values.joined(separator: " "))
        }
        if fullCombinations { result.append("FULLCOMB") }
        return result
    }
}
