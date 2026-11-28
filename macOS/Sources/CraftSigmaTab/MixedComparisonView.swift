import Charts
import SigmaCore
import SwiftUI

struct MeanComparisonForm: View {
    let source: AnalysisRun
    let worksheet: Worksheet
    let addResult: (AnalysisRun) -> Void
    @State private var selected: RegressionTerm?
    @State private var withControl = false
    @State private var controls: [String: Cell] = [:]
    @State private var method = MixedEffectsModel.ComparisonMethod.tukey
    @State private var alternative = Alternative.twoSided
    @State private var confidence = "95"
    @State private var error: String?
    @State private var calculation: Task<Void, Never>?

    private var term: RegressionTerm? { selected ?? source.comparisonTerms.first }
    private var variables: [MixedEffectsModel.PredictionVariable] { term.map(source.comparisonFactors) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Член модели", selection: Binding(get: { term }, set: { selected = $0; controls = [:] })) {
                ForEach(source.comparisonTerms, id: \.self) { term in
                    Text(term.predictorIDs.compactMap { id in source.comparisonFactors(for: term).first { $0.id == id }?.name }
                        .joined(separator: " × ")).tag(Optional(term))
                }
            }
            Picker("Сравнение", selection: $withControl) {
                Text("Все пары").tag(false)
                Text("С контролем").tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: withControl) { _, control in method = control ? .dunnett : .tukey }
            if withControl {
                ForEach(variables) { variable in
                    Picker("Контроль · \(variable.name)", selection: Binding(get: { controls[variable.id] ?? variable.levels.first },
                                                                           set: { controls[variable.id] = $0 })) {
                        ForEach(variable.levels, id: \.self) { level in Text(level.text).tag(Optional(level)) }
                    }
                }
                Picker("Альтернатива", selection: $alternative) {
                    Text("Двусторонняя").tag(Alternative.twoSided)
                    Text("Меньше контроля").tag(Alternative.less)
                    Text("Больше контроля").tag(Alternative.greater)
                }
            }
            Picker("Метод", selection: $method) {
                ForEach(MixedEffectsModel.ComparisonMethod.allCases.filter { withControl ? $0 != .tukey : $0 != .dunnett }, id: \.self) {
                    Text($0.title).tag($0)
                }
            }
            TextField("Уровень доверия, %", text: $confidence)
            if let calculation {
                Button("Отменить расчёт", action: calculation.cancel)
            } else {
                Button("Сравнить средние", action: run).buttonStyle(.borderedProminent).disabled(term == nil)
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .onDisappear { calculation?.cancel() }
    }

    private func run() {
        guard let term, let level = Double(confidence.replacingOccurrences(of: ",", with: ".")), level > 0, level < 100 else {
            error = "Укажите член модели и доверительную вероятность от 0 до 100%."
            return
        }
        let values = withControl ? Dictionary(uniqueKeysWithValues: variables.compactMap { variable in
            (controls[variable.id] ?? variable.levels.first).map { (variable.id, $0) }
        }) : [:]
        let method = method, alternative = withControl ? alternative : .twoSided
        let source = source, worksheet = worksheet
        error = nil
        calculation = Task {
            defer { calculation = nil }
            let work = Task.detached(priority: .userInitiated) {
                try source.compare(in: worksheet, terms: [term], methods: [method], controls: values, alternative: alternative,
                                   confidence: level / 100, cancellation: { try Task.checkCancellation() })
            }
            do {
                let compared = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                addResult(compared.report(in: worksheet, response: source.comparisonResponse ?? "Отклик"))
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct MixedComparisonIntervals: View {
    let result: MixedEffectsModel.ComparisonReport
    @State private var family = 0
    @State private var page = 0
    private let pageSize = 18

    var body: some View {
        if result.families.indices.contains(family) {
            let comparison = result.families[family]
            let rows = Array(comparison.pairs.dropFirst(page * pageSize).prefix(pageSize))
            VStack(alignment: .leading, spacing: 10) {
                if result.families.count > 1 {
                    Picker("Интервалы сравнения", selection: $family) {
                        ForEach(result.families.indices, id: \.self) { i in
                            Text("\(result.families[i].term) · \(result.families[i].method.title)").tag(i)
                        }
                    }
                    .onChange(of: family) { _, _ in page = 0 }
                }
                Chart {
                    RuleMark(x: .value("Нулевая разность", 0)).foregroundStyle(.secondary)
                    ForEach(rows.indices, id: \.self) { index in
                        let pair = rows[index]
                        if comparison.groups.indices.contains(pair.first), comparison.groups.indices.contains(pair.second) {
                            let name = "\(comparison.groups[pair.first].level) − \(comparison.groups[pair.second].level)"
                            RuleMark(xStart: .value("Нижняя граница", pair.lower ?? pair.difference),
                                     xEnd: .value("Верхняя граница", pair.upper ?? pair.difference), y: .value("Пара", name))
                            PointMark(x: .value("Разность средних", pair.difference), y: .value("Пара", name))
                        }
                    }
                }
                .frame(height: CGFloat(max(5, rows.count)) * 23)
                .chartXAxisLabel("Разность средних")
                .accessibilityLabel("Доверительные интервалы разностей средних")
                if comparison.alternative != .twoSided {
                    Text(comparison.alternative == .less ? "Показана верхняя доверительная граница." : "Показана нижняя доверительная граница.")
                        .foregroundStyle(.secondary)
                }
                if comparison.pairs.count > pageSize {
                    HStack {
                        Button("Назад") { page -= 1 }.disabled(page == 0)
                        Text("\(page * pageSize + 1)–\(page * pageSize + rows.count) из \(comparison.pairs.count)")
                        Button("Далее") { page += 1 }.disabled((page + 1) * pageSize >= comparison.pairs.count)
                    }
                }
            }
        }
    }
}
