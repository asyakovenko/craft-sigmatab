import SigmaCore
import SwiftUI

struct AutomaticRegressionAlternativeDialog: View {
    private enum Family: String, CaseIterable {
        case linear = "Линейная регрессия"
        case cart = "CART"
        case treeNet = "TreeNet"
        case forest = "Random Forests"
        case mars = "MARS"

        var command: String {
            switch self {
            case .linear: ""
            case .cart: "CART"
            case .treeNet: "TN"
            case .forest: "RF"
            case .mars: "MARS"
            }
        }

        var hasVariants: Bool { self != .linear && self != .cart }
    }

    let tables: [MinitabProjectTable]
    let workspace: Workspace
    var classification = false
    let submit: ([String]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var family = Family.linear
    @State private var tune = false
    @State private var number = 1
    @State private var rates = "0.01"
    @State private var fractions = "0.5 0.7"
    @State private var size = "6"
    @State private var depth = false
    @State private var treeNetPredictors = 1
    @State private var treeNetTrees = 300
    @State private var forestPredictors = 1
    @State private var forestTrees = 300
    @State private var splitSizes = "5"
    @State private var bootstrap = ""
    @State private var basis = 30
    @State private var minimumObservations = 0
    @State private var interactions = false
    @State private var submitted = false

    private var table: MinitabProjectTable? { tables.first { $0.section == family.rawValue } }
    private var models: [Int] {
        table?.rows.compactMap { $0.first?.number.flatMap(Int.init(exactly:)) }.filter { $0 > 0 } ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Выбрать альтернативную модель").font(.headline)
            Form {
                Picker("Семейство модели", selection: $family) {
                    ForEach(Family.allCases.filter { !classification || $0 != .mars }, id: \.self) { family in
                        Text(classification && family == .linear ? "Бинарная логистическая регрессия" : family.rawValue)
                            .tag(family)
                    }
                }
                if family.hasVariants {
                    Picker("Вариант", selection: $tune) {
                        Text("Существующая модель").tag(false)
                        Text("Новая модель").tag(true)
                    }
                    if tune { tuningFields }
                    else { existingFields }
                }
            }
            .disabled(workspace.sessionTask != nil)
            if submitted, let issue = workspace.sessionIssue {
                Text(issue).foregroundStyle(.red)
            }
            HStack {
                if submitted, workspace.sessionTask != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Отмена") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(workspace.sessionTask != nil)
                Button("Показать результаты") {
                    guard let clauses else { return }
                    submitted = submit(clauses)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(clauses == nil || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: classification ? 620 : 540)
        .onChange(of: family) { number = models.first ?? 1 }
        .onChange(of: depth) { size = depth ? "3" : "6" }
        .onChange(of: workspace.sessionTask == nil) { _, finished in
            if submitted, finished, workspace.sessionIssue == nil { dismiss() }
        }
    }

    @ViewBuilder
    private var existingFields: some View {
        if let table, !models.isEmpty {
            Picker("Номер модели", selection: $number) {
                ForEach(models, id: \.self) { Text(String($0)).tag($0) }
            }
            if let row = table.rows.first(where: { $0.first?.number == Double(number) }) {
                ForEach(Array(zip(table.headers.dropFirst(), row.dropFirst()).enumerated()), id: \.offset) { field in
                    LabeledContent(field.element.0, value: field.element.1.text)
                }
            }
        } else {
            TextField("Номер модели", value: $number, format: .number)
        }
    }

    @ViewBuilder
    private var tuningFields: some View {
        switch family {
        case .treeNet:
            TextField("Темп обучения", text: $rates, prompt: Text("Значения через пробел"))
            TextField("Доля подвыборки", text: $fractions, prompt: Text("Значения через пробел"))
            Picker("Ограничение роста дерева", selection: $depth) {
                Text("Конечные узлы").tag(false)
                Text("Глубина").tag(true)
            }
            TextField(depth ? "Максимальная глубина" : "Максимум конечных узлов", text: $size)
            TextField("Число предикторов на разбиение", value: $treeNetPredictors, format: .number)
            TextField("Максимум деревьев", value: $treeNetTrees, format: .number)
        case .forest:
            TextField("Число деревьев", value: $forestTrees, format: .number)
            TextField("Число предикторов на разбиение", value: $forestPredictors, format: .number)
            TextField("Минимальный размер узла для разбиения", text: $splitSizes, prompt: Text("До трёх значений"))
            TextField("Размер бутстрэп-выборки", text: $bootstrap, prompt: Text("Как в обучающей выборке"))
        case .mars:
            TextField("Максимум базисных функций", value: $basis, format: .number)
            TextField("Минимум наблюдений между узлами (0 — автоматически)", value: $minimumObservations, format: .number)
            Toggle("Разрешить взаимодействия второго порядка", isOn: $interactions)
        default: EmptyView()
        }
    }

    private var clauses: [String]? {
        if !family.hasVariants { return family == .linear ? [] : [family.command] }
        if !tune {
            guard number > 0, models.isEmpty || models.contains(number) else { return nil }
            return ["\(family.command) \(number)"]
        }
        switch family {
        case .treeNet:
            guard let rates = list(rates, maximum: 10, range: 0.0001...1),
                  let fractions = list(fractions, maximum: 10, range: Double.leastNonzeroMagnitude...1),
                  let sizes = list(size, maximum: 3, range: 2...(depth ? 1_000 : 2_000), integers: true),
                  (1...5_000).contains(treeNetTrees), treeNetPredictors > 0 else { return nil }
            return ["TN", "LRATE \(rates)", "SUBSAMPLE \(fractions)", "\(depth ? "MAXTDEPTH" : "MAXNODE") \(sizes)",
                    "NPRED \(treeNetPredictors)", "NTREE \(treeNetTrees)"]
        case .forest:
            guard (3...3_000).contains(forestTrees), forestPredictors > 0,
                  let sizes = list(splitSizes, maximum: 3, range: 2...Double(Int32.max), integers: true) else { return nil }
            var result = ["RF", "NTREE \(forestTrees)", "NPRED \(forestPredictors)", "NOSPLIT \(sizes)"]
            if !bootstrap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let value = list(bootstrap, maximum: 1, range: 5...Double(Int32.max), integers: true) else { return nil }
                result.append("BSIZE \(value)")
            }
            return result
        case .mars:
            guard (1...200).contains(basis), minimumObservations >= 0 else { return nil }
            return ["MARS", "BFUNCTIONS \(basis)", "MINOBS \(minimumObservations)", interactions ? "SINTERACT 2" : "NINTERACT"]
        default: return nil
        }
    }

    private func list(_ text: String, maximum: Int, range: ClosedRange<Double>, integers: Bool = false) -> String? {
        let parts = text.split(whereSeparator: \.isWhitespace)
        guard (1...maximum).contains(parts.count) else { return nil }
        let values = parts.compactMap { part -> String? in
            guard let value = Double(part.replacingOccurrences(of: ",", with: ".")), range.contains(value) else { return nil }
            return integers ? Int(exactly: value).map(String.init) : String(value)
        }
        return values.count == parts.count ? values.joined(separator: " ") : nil
    }
}
