import SigmaCore
import SwiftUI

struct ResponseSurfaceFields: View {
    struct Form: Sendable {
        var response: String?
        var factors: Set<String> = []
        var categorical: Set<String> = []
        var covariates: Set<String> = []
        var block: String?
        var weight: String?
        var coded = false
        var confidence = "95"
        var termList = ""
        var fullQuadratic = false
        var curvature = false
        var selectionMethod: RegressionSelection.Method?
        var useBIC = false
        var alphaEnter = ""
        var alphaRemove = ""
        var selectionDetails = false
        var effectPlots: Set<FactorialAnalysis.Graph> = [.pareto]
        var allEffectTerms: Int?
        var interval = PredictionIntervalKind.twoSided
        let screening: Bool
        private var defaultsApplied = false

        init(screening: Bool = false) { self.screening = screening }

        func centerColumn(in sheet: Worksheet) -> Column? {
            guard screening, let layout = sheet.factorialLayout, layout.plackettBurmanRuns != nil else { return nil }
            return sheet.columns.first { $0.id == layout.center && $0.values.contains(.number(0)) }
        }

        mutating func applyDefaults(_ sheet: Worksheet) {
            guard !defaultsApplied else { return }
            defaultsApplied = true
            let layout = ResponseSurfaceAnalysis.designColumns(for: sheet, screening: screening)
            let plackettBurman = layout?.plackettBurmanRuns != nil
            factors = Set(layout?.factors ?? [])
            categorical = plackettBurman ? [] : sheet.responseSurfacePlan?.categorical ?? []
            coded = layout?.coded ?? false
            if let id = layout?.block, let column = sheet.columns.first(where: { $0.id == id }),
               Set(column.values.filter { $0 != .missing }).count > 1 {
                block = id
            }
            let reserved = factors.union([layout?.block, layout?.center, layout?.standardOrder, layout?.runOrder].compactMap { $0 })
            response = sheet.columns.first { $0.kind == .numeric && !reserved.contains($0.id) }?.id
        }

        func result(in sheet: Worksheet, cancellation: () throws -> Void) throws -> AnalysisRun {
            func column(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
            guard let response = column(response),
                  let confidence = try ReliabilityDistributionIDFields.Form().number(confidence) else {
                throw SigmaError.invalid("Выберите отклик и задайте уровень доверия.")
            }
            let selected = sheet.columns.filter { factors.contains($0.id) }
            var options = ResponseSurfaceAnalysis.Options()
            options.categorical = categorical.intersection(factors)
            options.categorical.formUnion(selected.filter { $0.kind == .text }.map(\.id))
            options.coded = coded
            options.screening = screening
            options.effectPlots = effectPlots
            options.allEffectTerms = allEffectTerms
            options.confidence = confidence / 100
            options.interval = interval
            let layout = ResponseSurfaceAnalysis.designColumns(for: sheet, screening: screening)
            let center = centerColumn(in: sheet)
            options.plackettBurman = layout?.plackettBurmanRuns != nil
            options.curvature = curvature && center != nil
            options.fullQuadratic = !options.plackettBurman && fullQuadratic
            options.levels = layout?.levels.filter {
                factors.contains($0.key) && (options.plackettBurman || !options.categorical.contains($0.key))
            } ?? [:]
            if screening {
                if let selectionMethod {
                    let parser = ReliabilityDistributionIDFields.Form()
                    var selection = RegressionSelection(method: selectionMethod)
                    selection.useBIC = useBIC
                    selection.showDetails = selectionDetails
                    if selectionMethod == .forward || selectionMethod == .stepwise {
                        selection.alphaEnter = try parser.number(alphaEnter).map { $0 / 100 }
                    }
                    if selectionMethod == .backward || selectionMethod == .stepwise {
                        selection.alphaRemove = try parser.number(alphaRemove).map { $0 / 100 }
                    }
                    if options.curvature, let center { selection.force = [RegressionTerm([center.id])] }
                    options.selection = selection
                }
                let tokens = termList.uppercased().split { $0.isWhitespace || $0 == "," }
                if !tokens.isEmpty {
                    let used = factors.union(covariates).union([block, center?.id].compactMap { $0 })
                    options.terms = try tokens.map { token in
                        let ids = token.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
                        guard ids.count <= 2, ids.allSatisfy(used.contains) else {
                            throw SigmaError.invalid("Укажите выбранные столбцы в членах модели.")
                        }
                        return RegressionTerm(ids)
                    }
                }
            }
            let covariateColumns = sheet.columns.filter { covariates.contains($0.id) }
            let fit = try ResponseSurfaceAnalysis.fit(response: response, factors: selected, covariates: covariateColumns, block: column(block), center: center,
                                                      weights: column(weight), options: options, cancellation: cancellation)
            return ResponseSurfaceAnalysis.report(fit, in: sheet, screening: screening)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form

    var body: some View {
        picker("Отклик", selection: $form.response, choices: numeric, optional: false)
        DisclosureGroup("Факторы") {
            ForEach(sheet.columns.filter { !$0.values.allSatisfy { $0 == .missing } && $0.id != form.response
                && $0.id != form.block && $0.id != form.weight && !form.covariates.contains($0.id) }) { column in
                Toggle(column.name, isOn: toggle($form.factors, column.id))
                if form.factors.contains(column.id), column.kind != .text {
                    Toggle("Категориальный фактор", isOn: toggle($form.categorical, column.id))
                        .font(.caption)
                        .padding(.leading, 15)
                }
            }
        }
        DisclosureGroup("Параметры модели") {
            let candidates = sheet.columns.filter { !form.factors.contains($0.id) && !form.covariates.contains($0.id) && $0.id != form.response }
            picker("Блоки", selection: $form.block, choices: candidates, optional: true)
            picker("Веса", selection: $form.weight, choices: candidates.filter { $0.kind == .numeric }, optional: true)
            Toggle("Данные в кодированных единицах", isOn: $form.coded)
            TextField("Уровень доверия, %", text: $form.confidence)
            if form.screening {
                Picker("Доверительный интервал", selection: $form.interval) {
                    ForEach(PredictionIntervalKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                DisclosureGroup("Ковариаты") {
                    ForEach(numeric.filter { !form.factors.contains($0.id) && $0.id != form.response
                        && $0.id != form.block && $0.id != form.weight }) { column in
                        Toggle(column.name, isOn: toggle($form.covariates, column.id))
                    }
                }
                TextField("Члены модели", text: $form.termList, prompt: Text("C5 C7 C7*C9"))
                if form.centerColumn(in: sheet) != nil {
                    Toggle("Проверка кривизны по центральным точкам", isOn: $form.curvature)
                }
                if sheet.factorialLayout?.plackettBurmanRuns == nil, form.termList.trimmingCharacters(in: .whitespaces).isEmpty {
                    Toggle("Полная квадратичная модель", isOn: $form.fullQuadratic)
                }
                screeningSelectionFields
                screeningEffectFields
            }
        }
    }

    private var numeric: [Column] { sheet.columns.filter { $0.kind != .text } }

    private var screeningEffectFields: some View {
        DisclosureGroup("Графики эффектов") {
            ForEach(FactorialAnalysis.Graph.allCases.filter(FactorialAnalysis.Graph.effects.contains), id: \.self) { graph in
                Toggle(graph.title, isOn: Binding(
                    get: { form.effectPlots.contains(graph) },
                    set: { enabled in
                        if enabled { form.effectPlots.insert(graph) } else { form.effectPlots.remove(graph) }
                    }
                ))
            }
            if !form.effectPlots.isEmpty {
                Picker("Члены на графиках", selection: $form.allEffectTerms) {
                    Text("Только члены модели").tag(Int?.none)
                    if form.selectionMethod == nil {
                        Text("Все основные эффекты").tag(Int?.some(1))
                        Text("До второго порядка").tag(Int?.some(2))
                    } else {
                        Text("Все кандидаты отбора").tag(Int?.some(2))
                    }
                }
            }
        }
        .onChange(of: form.selectionMethod) { _, method in
            if method != nil, form.allEffectTerms != nil { form.allEffectTerms = 2 }
        }
    }

    private var screeningSelectionFields: some View {
        DisclosureGroup("Отбор членов") {
            Picker("Метод", selection: $form.selectionMethod) {
                Text("Нет").tag(RegressionSelection.Method?.none)
                ForEach(RegressionSelection.Method.allCases.filter { $0 != .validation }, id: \.self) {
                    Text($0.title).tag(Optional($0))
                }
            }
            if let method = form.selectionMethod {
                if method == .information {
                    Picker("Критерий", selection: $form.useBIC) {
                        Text("AICc").tag(false)
                        Text("BIC").tag(true)
                    }
                }
                if method == .forward || method == .stepwise {
                    TextField("Уровень для включения, %", text: $form.alphaEnter, prompt: Text(method == .forward ? "25" : "15"))
                }
                if method == .backward || method == .stepwise {
                    TextField("Уровень для исключения, %", text: $form.alphaRemove, prompt: Text(method == .backward ? "10" : "15"))
                }
                Toggle("Коэффициенты на каждом шаге", isOn: $form.selectionDetails)
            }
        }
    }

    private func picker(_ title: String, selection: Binding<String?>, choices: [Column], optional: Bool) -> some View {
        Picker(title, selection: selection) {
            Text(optional ? "Нет" : "Выберите столбец").tag(String?.none)
            ForEach(choices) { Text("\($0.id)   \($0.name)").tag(Optional($0.id)) }
        }
    }

    private func toggle(_ values: Binding<Set<String>>, _ id: String) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(id) }, set: { selected in
            if selected { values.wrappedValue.insert(id) } else { values.wrappedValue.remove(id) }
        })
    }
}
