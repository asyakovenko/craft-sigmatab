import SigmaCore
import SwiftUI

struct FactorialAnalysisFields: View {
    struct Form: Sendable {
        var response: String?
        var factors: [String] = []
        var covariates: [String] = []
        var block: String?
        var center: String?
        var weight: String?
        var order: String?
        var interactionOrder = 2
        var customTerms = ""
        var meanTerms = ""
        var confidence = "95"
        var interval = PredictionIntervalKind.twoSided
        var trials: String?
        var fixedCount = ""
        var variabilityMethod = FactorialAnalysis.VariabilityMethod.leastSquares
        var eventName = "Событие"
        var link = BinaryLogistic.Link.logit
        var hosmerGroups = "10"
        var pearson = false
        var sequential = false
        var coded = false
        var general = false
        var reversed: Set<String> = []
        var residual = FactorialAnalysis.Residual.raw
        var graphs: Set<FactorialAnalysis.Graph> = [.pareto]
        var screening = false
        var responseSurface = false
        var categorical = Set<String>()
        var quadratic = false
        var modelSelection: RegressionSelection.Method?
        var useBIC = false
        var allEffectTerms: Int?
        var alphaEnter = ""
        var alphaRemove = ""
        private var defaultsApplied = false

        init(screening: Bool = false, responseSurface: Bool = false) {
            self.screening = screening
            self.responseSurface = responseSurface
            self.quadratic = responseSurface
        }

        mutating func applyDefaults(in sheet: Worksheet, variability: Bool = false) {
            guard !defaultsApplied else { return }
            defaultsApplied = true
            let layout = screening || responseSurface
                ? ResponseSurfaceAnalysis.designColumns(for: sheet, screening: screening) : sheet.factorialLayout
            guard let layout else { return }
            general = !variability && layout.isGeneralFull == true
            factors = layout.factors
            block = layout.block.flatMap { id in
                let values = sheet.columns.first { $0.id == id }?.values ?? []
                return Set(values.filter { $0 != .missing }).count > 1 ? id : nil
            }
            center = screening || responseSurface ? nil : layout.center.flatMap { id in
                sheet.columns.first { $0.id == id }?.values.contains(.number(0)) == true ? id : nil
            }
            order = layout.runOrder
            coded = layout.coded
            if variability, let prepared = sheet.columns.last(where: { sheet.variabilityInputs?[$0.id] != nil }) {
                response = prepared.id
                usePreparedCounts(in: sheet)
            }
            if screening || responseSurface {
                if responseSurface { categorical = sheet.responseSurfacePlan?.categorical ?? [] }
                let reserved = Set(factors + [layout.block, layout.center, layout.runOrder, layout.standardOrder].compactMap { $0 })
                let responses = sheet.columns.filter { $0.kind == .numeric && !reserved.contains($0.id) }
                trials = responses.first { $0.name.localizedCaseInsensitiveContains("trials")
                    || (responseSurface && $0.name.localizedCaseInsensitiveContains("samples")) }?.id ?? responses.dropFirst().first?.id
                response = responses.first { $0.id != trials }?.id
            }
        }

        mutating func usePreparedCounts(in sheet: Worksheet) {
            guard let response, let binding = sheet.variabilityInputs?[response] else { return }
            switch binding.counts {
            case .column(let id):
                trials = id
                fixedCount = ""
            case .constant(let number):
                trials = nil
                fixedCount = String(number)
            }
        }

        private struct Inputs {
            let response: Column
            let factors: [Column]
            let covariates: [Column]
            let block: Column?
            let center: Column?
            let weight: Column?
            let order: Column?
            let options: FactorialAnalysis.Options
        }

        private func inputs(in sheet: Worksheet) throws -> Inputs {
            guard sheet.factorialLayout?.splitPlot == nil else {
                throw SigmaError.invalid("План с целыми участками требует модели с отдельной ошибкой целых участков.")
            }
            func column(_ id: String?) -> Column? { sheet.columns.first { $0.id == id } }
            let columns = factors.compactMap(column)
            guard let response = column(response), columns.count == factors.count, factors.count >= 2,
                  let percent = try ReliabilityDistributionIDFields.Form().number(confidence) else {
                throw SigmaError.invalid("Укажите отклик, уровень доверия и не менее двух факторов.")
            }
            let covariates = covariates.compactMap(column)
            let plackettBurman = screening && sheet.factorialLayout?.plackettBurmanRuns != nil
            let block = column(block), center = (responseSurface || general || (screening && !plackettBurman)) ? nil : column(center)
            var options = FactorialAnalysis.Options()
            options.confidence = percent / 100
            options.generalFull = general
            options.coded = general ? sheet.factorialLayout?.isGeneralFull == true && sheet.factorialLayout?.coded == true : coded
            options.residual = residual
            options.graphs = general ? graphs.intersection(FactorialAnalysis.Graph.residuals.union([.pareto])) : graphs
            options.intervalType = interval.rawValue
            let layout = screening || responseSurface
                ? ResponseSurfaceAnalysis.designColumns(for: sheet, screening: screening) : sheet.factorialLayout
            if screening || responseSurface {
                let categories = responseSurface ? categorical : plackettBurman ? [] : sheet.responseSurfacePlan?.categorical ?? []
                options.screeningCategories = categories.union(columns.filter { $0.kind == .text }.map(\.id)).intersection(factors)
            }
            let extra = (covariates + [block, center].compactMap { $0 }).map { RegressionTerm([$0.id]) }
            func parseTerms(_ text: String) -> [RegressionTerm] {
                text.uppercased().split { $0.isWhitespace || $0 == "," }.map { item in
                    RegressionTerm(item.split(whereSeparator: { $0 == "*" || $0 == "×" }).map(String.init))
                }
            }
            let entries = parseTerms(customTerms)
            if !entries.isEmpty {
                options.terms = extra + entries
            } else if screening || responseSurface {
                let categories = options.screeningCategories ?? []
                let fullQuadratic = quadratic && !plackettBurman
                let squares = fullQuadratic ? factors.filter { !categories.contains($0) }.map { RegressionTerm([$0, $0]) } : []
                options.terms = extra + (try FactorialAnalysis.factorialTerms(factors, through: fullQuadratic ? 2 : 1)) + squares
            } else {
                options.terms = extra + (try FactorialAnalysis.factorialTerms(factors, through: min(interactionOrder, factors.count)))
            }
            options.meanTerms = parseTerms(meanTerms)
            for factor in columns {
                if general || (responseSurface && options.screeningCategories?.contains(factor.id) == true) {
                    if let levels = layout?.levels[factor.id] ?? factor.levelOrder {
                        options.levels[factor.id] = levels
                    }
                    continue
                }
                if let pair = layout?.levels[factor.id], pair.count == 2 {
                    options.levels[factor.id] = reversed.contains(factor.id) ? Array(pair.reversed()) : pair
                } else if reversed.contains(factor.id) {
                    let points = column(self.center)?.values
                    let levels = Set(factor.values.enumerated().compactMap { index, value in
                        value != .missing && points?[index] != .number(0) ? value : nil
                    })
                    if levels.count == 2 {
                        options.levels[factor.id] = levels.sorted {
                            if let a = $0.number, let b = $1.number { return a > b }
                            return $0.text > $1.text
                        }
                    }
                }
            }
            return Inputs(response: response, factors: columns, covariates: covariates, block: block, center: center,
                          weight: column(weight), order: column(order), options: options)
        }

        func outcome(in sheet: Worksheet, cancellation: () throws -> Void = {}) throws -> FactorialAnalysis.Outcome {
            let input = try inputs(in: sheet)
            return try FactorialAnalysis.fit(response: input.response, factors: input.factors, covariates: input.covariates,
                                             block: input.block, center: input.center, weight: input.weight,
                                             order: input.order, options: input.options, cancellation: cancellation)
        }

        func variabilityOutcome(in sheet: Worksheet, cancellation: () throws -> Void) throws -> FactorialAnalysis.Outcome {
            let input = try inputs(in: sheet)
            let counts = sheet.columns.first { $0.id == trials }
            let count = counts == nil ? try ReliabilityDistributionIDFields.Form().number(fixedCount) : nil
            return try FactorialAnalysis.fitVariability(response: input.response, counts: counts, count: count,
                                                        factors: input.factors, covariates: input.covariates,
                                                        block: input.block, center: input.center, order: input.order,
                                                        method: variabilityMethod, options: input.options, cancellation: cancellation)
        }

        func binaryOutcome(in sheet: Worksheet, cancellation: () throws -> Void = {}) throws -> BinaryFactorialAnalysis.Outcome {
            let input = try inputs(in: sheet)
            guard let trials = sheet.columns.first(where: { $0.id == trials }),
                  let groups = Int(hosmerGroups.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw SigmaError.invalid("Выберите столбец числа испытаний и укажите число групп Хосмера — Лемешоу.")
            }
            var options = BinaryFactorialAnalysis.Options()
            options.model = input.options
            options.eventName = eventName
            options.link = link
            options.hosmerGroups = groups
            options.pearson = pearson
            options.sequential = sequential
            options.plackettBurman = screening && sheet.factorialLayout?.plackettBurmanRuns != nil
            options.responseSurface = responseSurface
            options.allEffectTerms = allEffectTerms
            if let modelSelection {
                var selection = RegressionSelection(method: modelSelection)
                selection.useBIC = useBIC
                let parser = ReliabilityDistributionIDFields.Form()
                if modelSelection == .forward || modelSelection == .stepwise {
                    selection.alphaEnter = try parser.number(alphaEnter).map { $0 / 100 }
                }
                if modelSelection == .backward || modelSelection == .stepwise {
                    selection.alphaRemove = try parser.number(alphaRemove).map { $0 / 100 }
                }
                if options.plackettBurman, let center = input.center { selection.force = [RegressionTerm([center.id])] }
                options.selection = selection
            }
            return try BinaryFactorialAnalysis.fit(response: input.response, trials: trials, factors: input.factors,
                                                   covariates: input.covariates, block: input.block, center: input.center,
                                                   weight: input.weight, order: input.order, options: options,
                                                   cancellation: cancellation)
        }
    }

    let sheet: Worksheet
    @Binding var form: Form
    var binary = false
    var variability = false
    @State private var showRoles = false
    @State private var showGraphs = false

    var body: some View {
        picker(variability ? "Стандартные отклонения" : binary ? "Число событий" : "Отклик",
               value: $form.response, choices: numeric.filter { $0.id != form.trials })
            .onChange(of: form.response) { _, _ in
                if variability { form.usePreparedCounts(in: sheet) }
            }
        if variability {
            picker("Столбец числа повторов", value: $form.trials, choices: numeric.filter { $0.id != form.response })
            if form.trials == nil { TextField("Число повторов для каждого опыта", text: $form.fixedCount) }
            Picker("Метод оценивания", selection: $form.variabilityMethod) {
                ForEach(FactorialAnalysis.VariabilityMethod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .onChange(of: form.variabilityMethod) { _, method in
                if method == .maximumLikelihood && form.residual == .deleted { form.residual = .standardized }
            }
        } else if !form.screening && !form.responseSurface {
            Toggle("Общий полный факторный план", isOn: $form.general)
        }
        if binary {
            picker("Число испытаний", value: $form.trials, choices: numeric.filter { $0.id != form.response })
            TextField("Название события", text: $form.eventName)
            Picker("Связь", selection: $form.link) {
                ForEach(BinaryLogistic.Link.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        DisclosureGroup("Факторы") {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(sheet.columns.filter { $0.id != form.response && !form.covariates.contains($0.id) && !specialIDs.contains($0.id) }) { column in
                    Toggle(column.name, isOn: selection($form.factors, id: column.id))
                    if form.responseSurface && form.factors.contains(column.id) && column.kind != .text {
                        Toggle("Категориальный", isOn: Binding(
                            get: { form.categorical.contains(column.id) },
                            set: { on in
                                if on { form.categorical.insert(column.id) } else { form.categorical.remove(column.id) }
                            }))
                            .font(.caption).padding(.leading, 15)
                    }
                    if form.factors.contains(column.id) && !form.coded && !form.general && !form.categorical.contains(column.id) {
                        Toggle("Поменять уровни", isOn: Binding(
                            get: { form.reversed.contains(column.id) },
                            set: { on in
                                if on { form.reversed.insert(column.id) }
                                else { form.reversed.remove(column.id) }
                            }))
                            .font(.caption)
                            .padding(.leading, 15)
                    }
                }
            }
            .padding(.top, 7)
        }
        if form.screening || form.responseSurface {
            if form.customTerms.isEmpty, sheet.factorialLayout?.plackettBurmanRuns == nil {
                Toggle("Полная квадратичная модель", isOn: $form.quadratic)
            }
            Picker("Отбор членов", selection: $form.modelSelection) {
                Text("Нет").tag(RegressionSelection.Method?.none)
                ForEach(RegressionSelection.Method.allCases.filter { $0 != .validation }, id: \.self) {
                    Text($0.title).tag(Optional($0))
                }
            }
            if form.modelSelection == .forward || form.modelSelection == .stepwise {
                TextField("Уровень для включения, %", text: $form.alphaEnter)
            }
            if form.modelSelection == .backward || form.modelSelection == .stepwise {
                TextField("Уровень для исключения, %", text: $form.alphaRemove)
            }
            if form.modelSelection == .information {
                Picker("Критерий", selection: $form.useBIC) {
                    Text("AICc").tag(false)
                    Text("BIC").tag(true)
                }
            }
        } else if form.factors.count >= 2, form.customTerms.isEmpty {
            Picker("Порядок взаимодействий", selection: $form.interactionOrder) {
                ForEach(1...form.factors.count, id: \.self) { Text(String($0)).tag($0) }
            }
            .onChange(of: form.factors.count) { _, count in
                form.interactionOrder = max(1, min(form.interactionOrder, count))
            }
        }
        DisclosureGroup("Модель и столбцы плана", isExpanded: $showRoles) {
            VStack(alignment: .leading, spacing: 7) {
                TextField("Члены, например C5 C6 C5*C6", text: $form.customTerms)
                TextField("Члены для средних, например C5 C5*C6", text: $form.meanTerms)
                let candidates = sheet.columns.filter { $0.id != form.response && !form.factors.contains($0.id)
                    && (!variability || $0.id != form.trials) }
                let controls = candidates.filter { !form.covariates.contains($0.id) }
                picker("Блоки", value: $form.block, choices: controls)
                if !form.responseSurface && !form.general && (!form.screening || sheet.factorialLayout?.plackettBurmanRuns != nil) {
                    picker("Центральные точки", value: $form.center, choices: controls.filter { $0.kind == .numeric })
                }
                if !variability {
                    picker("Веса", value: $form.weight, choices: controls.filter { $0.kind == .numeric })
                }
                picker("Порядок опытов", value: $form.order, choices: controls.filter { $0.kind != .text })
                DisclosureGroup("Ковариаты") {
                    ForEach(candidates.filter { $0.kind != .text && !specialIDs.contains($0.id) }) { column in
                        Toggle(column.name, isOn: selection($form.covariates, id: column.id))
                    }
                }
                TextField("Доверительный уровень, %", text: $form.confidence)
                Picker("Доверительный интервал", selection: $form.interval) {
                    ForEach(PredictionIntervalKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if binary {
                    TextField("Группы Хосмера — Лемешоу", text: $form.hosmerGroups)
                    Toggle("Последовательные девиансы", isOn: $form.sequential)
                }
                if !form.general { Toggle("Кодированные уровни", isOn: $form.coded) }
            }
            .padding(.top, 7)
        }
        DisclosureGroup("Графики", isExpanded: $showGraphs) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(FactorialAnalysis.Graph.allCases.filter { !form.general || $0 == .pareto || FactorialAnalysis.Graph.residuals.contains($0) }, id: \.self) { graph in
                    Toggle(graph.title, isOn: Binding(get: { form.graphs.contains(graph) }, set: { on in
                        if on { form.graphs.insert(graph) }
                        else { form.graphs.remove(graph) }
                    }))
                }
                if (form.screening || form.responseSurface) && !form.graphs.isDisjoint(with: FactorialAnalysis.Graph.effects) {
                    Picker("Члены на графиках", selection: $form.allEffectTerms) {
                        Text("Только члены модели").tag(Int?.none)
                        if form.modelSelection == nil {
                            Text("Все основные эффекты").tag(Int?.some(1))
                            Text("До второго порядка").tag(Int?.some(2))
                        } else {
                            Text("Все кандидаты отбора").tag(Int?.some(2))
                        }
                    }
                }
                if !form.graphs.isDisjoint(with: FactorialAnalysis.Graph.residuals) {
                    if binary { Toggle("Остатки Пирсона", isOn: $form.pearson) }
                    Picker("Тип остатков", selection: $form.residual) {
                        ForEach(FactorialAnalysis.Residual.allCases.filter {
                            !variability || form.variabilityMethod == .leastSquares || $0 != .deleted
                        }, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            .padding(.top, 7)
        }
        .onChange(of: form.modelSelection) { _, method in
            if method != nil, form.allEffectTerms != nil { form.allEffectTerms = 2 }
        }
    }

    private var numeric: [Column] {
        sheet.columns.filter { (binary || variability ? $0.kind == .numeric : $0.kind != .text) && !form.factors.contains($0.id) }
    }
    private var specialIDs: Set<String> { Set([form.trials, form.block, form.center, form.weight, form.order].compactMap { $0 }) }

    private func picker(_ title: String, value: Binding<String?>, choices: [Column]) -> some View {
        Picker(title, selection: value) {
            Text("Выберите столбец").tag(String?.none)
            ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private func selection(_ values: Binding<[String]>, id: String) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(id) }, set: { enabled in
            if enabled { values.wrappedValue.append(id) }
            else { values.wrappedValue.removeAll { $0 == id } }
        })
    }
}

struct BinaryResponseSurfaceDialog: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var form = FactorialAnalysisFields.Form(responseSurface: true)
    @State private var task: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sheet = workspace.activeSheet {
                Form { FactorialAnalysisFields(sheet: sheet, form: $form, binary: true) }
                    .formStyle(.grouped)
                    .onAppear { form.applyDefaults(in: sheet) }
                    .disabled(task != nil)
                if let error { Text(error).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Отмена") { dismissWindow(id: "BRSREG") }.keyboardShortcut(.cancelAction)
                    Button("Выполнить", action: run).keyboardShortcut(.defaultAction)
                        .disabled(task != nil || workspace.sessionTask != nil)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 560, minHeight: 570)
        .onDisappear { task?.cancel() }
    }

    private func run() {
        guard workspace.commitEditing(), let source = workspace.activeSheet else { return }
        let form = self.form
        let projectID = workspace.projectID
        let columns = form.factors + form.covariates + [form.response, form.trials, form.block, form.weight, form.order].compactMap { $0 }
        error = nil
        task = Task {
            defer { task = nil }
            let computation = Task.detached(priority: .userInitiated) {
                try form.binaryOutcome(in: source, cancellation: Task.checkCancellation).result.report(in: source, sourceColumns: columns)
            }
            do {
                let report = try await withTaskCancellationHandler(operation: { try await computation.value },
                    onCancel: { computation.cancel() })
                try Task.checkCancellation()
                guard workspace.projectID == projectID, workspace.activeSheet?.dataRevision == source.dataRevision else { return }
                workspace.addResult(report)
                dismissWindow(id: "BRSREG")
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
