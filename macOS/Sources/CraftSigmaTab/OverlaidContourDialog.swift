import SigmaCore
import SwiftUI

struct OverlaidContourDialog: View {
    @Bindable var workspace: Workspace
    var family: OverlaidContour.Family = .linear
    enum Mode { case overlaid, contour, surface }
    var mode: Mode = .overlaid
    private var modelPlot: Bool { mode != .overlaid }
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var response = ""
    @State private var allPairs = false
    @State private var panel = true
    @State private var count = ""
    @State private var levels = ""
    @State private var codedUnits = false
    @State private var contourFill = true
    @State private var contourLines = true
    @State private var designSymbols = true
    @State private var wireframe = false
    @State private var zMinimum = ""
    @State private var zMaximum = ""
    @State private var low = [String:String]()
    @State private var high = [String:String]()
    @State private var held = [String:String]()
    @State private var x = ""
    @State private var y = ""
    @State private var title = ""
    @State private var submitted = false
    @State private var issue: String?

    private var regressionFamily: FactorialEffectsPlot.RegressionFamily? {
        switch family {
        case .linear: .linear
        case .generalLinear: .generalLinear
        case .binary: .binary
        case .poisson: .poisson
        case .definitiveScreening: .definitiveScreening
        case .factorial, .responseSurface: nil
        }
    }

    private var models: [(id: String, fit: PredictionFit, run: UUID)] {
        guard let sheet = workspace.activeSheet else { return [] }
        var seen = Set<String>()
        return (workspace.project?.runs ?? []).reversed().compactMap { run in
            let candidate = if family == .factorial { run.factorialGraphModel }
                else if family == .responseSurface { OverlaidContour.responseDesignModel(in: run, sheet: sheet, family: .responseSurface) }
                else if family == .definitiveScreening { OverlaidContour.responseDesignModel(in: run, sheet: sheet, family: .definitiveScreening) }
                else if modelPlot { regressionFamily?.model(in: run) }
                else { OverlaidContour.model(in: run) }
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let model = candidate,
                  let id = model.responseIdentity.id ?? sheet.columns.first(where:{ $0.name == model.responseIdentity.name })?.id,
                  family.hasDesignUnits || OverlaidContour.family(of: model, from: run) == family else { return nil }
            if family == .factorial, OverlaidContour.factorialAxes(for: model, in: sheet).count < 2 { return nil }
            if family == .definitiveScreening, OverlaidContour.screeningAxes(for: model, in: sheet).count < 2 { return nil }
            if family == .responseSurface || (modelPlot && family == .generalLinear),
               model.predictors.filter({ !$0.isCategorical }).count < 2 { return nil }
            guard seen.insert(id).inserted else { return nil }
            return (id, model, run.id)
        }
    }
    private var selectedModels: [(id: String, fit: PredictionFit, run: UUID)] {
        models.filter { modelPlot ? $0.id == response : selected.contains($0.id) }
    }
    private var selectedFits: [PredictionFit] { selectedModels.map(\.fit) }
    private var fields: [RegressionPredictor] {
        var seen = Set<String>()
        return selectedFits.flatMap(\.predictors).filter { seen.insert($0.id).inserted }
    }
    private var continuous: [RegressionPredictor] {
        if family == .factorial, let sheet = workspace.activeSheet {
            return OverlaidContour.factorialAxes(for: selectedFits, in: sheet)
        }
        if family == .definitiveScreening, let sheet = workspace.activeSheet {
            return OverlaidContour.screeningAxes(for: selectedFits, in: sheet)
        }
        return fields.filter { !$0.isCategorical }
    }
    private var continuousHolds: [RegressionPredictor] {
        guard family == .factorial || (family == .definitiveScreening && !modelPlot)
        else { return fields.filter { !$0.isCategorical } }
        let axes = continuous
        let ids = Set(axes.map(\.id))
        return axes + fields.filter { !$0.isCategorical && !ids.contains($0.id) }
    }
    private func commonLevels(for field: RegressionPredictor) -> [Cell] {
        OverlaidContour.commonLevels(for: field, in: selectedFits)
    }
    private func binding(_ store: Binding<[String:String]>,_ id: String) -> Binding<String> {
        Binding(get:{ store.wrappedValue[id] ?? "" },set:{ store.wrappedValue[id] = $0 })
    }
    var body: some View {
        let noSharedLevel = !modelPlot && fields.contains { $0.isCategorical && commonLevels(for: $0).isEmpty }
        let mixedResponses = family.isResponseDesign
            && Set(selectedFits.map { OverlaidContour.family(of: $0) }).count > 1
        Form {
            if modelPlot {
                Picker("Отклик", selection: $response) {
                    ForEach(models, id: \.id) { entry in Text(entry.fit.responseIdentity.name).tag(entry.id) }
                }
                if continuous.count > 2 {
                    Toggle("Все пары непрерывных переменных", isOn: $allPairs)
                    if allPairs { Toggle("Общая панель", isOn: $panel) }
                }
                if mode == .surface {
                    Toggle("Каркас", isOn: $wireframe)
                    TextField("Нижняя граница Z", text: $zMinimum, prompt: Text("Авто"))
                    TextField("Верхняя граница Z", text: $zMaximum, prompt: Text("Авто"))
                } else {
                    TextField("Число уровней", text: $count, prompt: Text("Авто (2–11)"))
                        .disabled(!levels.isEmpty)
                    TextField("Заданные уровни", text: $levels, prompt: Text("Разделите значения пробелами"))
                    if family == .factorial {
                        Toggle("Заливка областей", isOn: $contourFill)
                        Toggle("Линии контуров", isOn: $contourLines)
                        Toggle("Символы в точках плана", isOn: $designSymbols)
                    }
                }
            } else {
                Section("Отклики и допустимые границы") {
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(models, id: \.id) { entry in
                                let id = entry.id, label = entry.fit.responseIdentity.name
                                HStack {
                                    Toggle(label, isOn: Binding(get: { selected.contains(id) }, set: { used in
                                        if used { selected.insert(id) } else { selected.remove(id) }
                                    })).disabled(!selected.contains(id) && selected.count >= OverlaidContour.maximumResponses)
                                    Spacer()
                                    TextField("Нижняя", text: binding($low, id)).frame(width: 100)
                                        .accessibilityLabel("Нижняя граница " + label)
                                    TextField("Верхняя", text: binding($high, id)).frame(width: 100)
                                        .accessibilityLabel("Верхняя граница " + label)
                                }
                            }
                        }
                    }.frame(maxHeight: 220)
                }
            }
            if family.hasDesignUnits {
                Picker("Единицы осей", selection: $codedUnits) {
                    Text("Естественные").tag(false)
                    Text("Кодированные").tag(true)
                }
                if !selectedModels.isEmpty {
                    DisclosureGroup(modelPlot ? "Сведения о модели" : "Сведения о моделях") {
                        ForEach(selectedModels, id: \.id) { entry in
                            let fit = entry.fit
                            let names = Dictionary(uniqueKeysWithValues: fit.predictors.map { ($0.id, $0.name) })
                            if !modelPlot { Text(fit.responseIdentity.name).font(.callout.bold()) }
                            Text(FactorialCubePlot.fittedTerms(in: fit).map { term in
                                term.map { names[$0] ?? $0 }.joined(separator: " × ")
                            }.joined(separator: ", ")).textSelection(.enabled)
                        }
                    }
                }
            }
            if models.isEmpty {
                Text(family == .factorial ? "Подгоните модель факторного плана с двумя непрерывными факторами."
                     : family == .responseSurface ? "Подгоните модель поверхности отклика с двумя непрерывными переменными."
                     : family == .definitiveScreening ? "Подгоните модель отсеивающего плана с двумя непрерывными факторами."
                     : family == .generalLinear ? "Подгоните общую линейную модель на активном листе."
                     : "Подгоните модель выбранного типа на активном листе.")
            }
            if !allPairs {
                Picker("Ось X", selection: $x) { ForEach(continuous, id: \.id) { Text($0.name).tag($0.id) } }
                Picker("Ось Y", selection: $y) { ForEach(continuous, id: \.id) { Text($0.name).tag($0.id) } }
            }
            ForEach(fields.filter { allPairs || ($0.id != x && $0.id != y) }, id: \.id) { field in
                if field.isCategorical {
                    Picker("Значение " + field.name,selection:binding($held,field.id)) {
                        ForEach(commonLevels(for: field), id: \.self) { Text($0.text).tag($0.text) }
                    }
                } else { TextField("Значение " + field.name,text:binding($held,field.id)) }
            }
            TextField("Заголовок",text:$title)
            if mixedResponses { Text("Выберите модели с одним типом отклика.").foregroundStyle(.red) }
            if noSharedLevel { Text("У выбранных моделей нет общего уровня одного из факторов.").foregroundStyle(.red) }
            if let message = issue ?? (submitted ? workspace.sessionIssue ?? workspace.error : nil) { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить") { submit() }.keyboardShortcut(.defaultAction)
                    .disabled((modelPlot ? response.isEmpty : selected.isEmpty) || (!allPairs && x == y)
                              || continuous.count < 2 || noSharedLevel || mixedResponses || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width:560)
        .onAppear {
            if (family == .factorial || (family == .definitiveScreening && modelPlot)), let sheet = workspace.activeSheet {
                codedUnits = family.isCodedWorksheet(sheet)
            }
            if modelPlot { response = models.first?.id ?? "" }
            else {
                let available = models
                if family.isResponseDesign, let fit = available.first?.fit {
                    let kind = OverlaidContour.family(of: fit)
                    selected = Set(available.filter { OverlaidContour.family(of: $0.fit) == kind }.prefix(2).map(\.id))
                } else {
                    selected = Set(available.prefix(2).map(\.id))
                }
            }
            updateFields()
        }
        .onChange(of: response) { _, _ in
            if family == .generalLinear || family.hasDesignUnits { held.removeAll() }
            updateFields()
        }
        .onChange(of:selected) { _,_ in updateFields() }
        .onChange(of:workspace.sessionTask == nil) { _,done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }

    private func updateFields() {
        guard let sheet = workspace.activeSheet else { return }
        let ids = continuous.map(\.id)
        if ids.count <= 2 { allPairs = false }
        if !ids.contains(x) { x = ids.first ?? "" }
        if !ids.contains(y) || x == y { y = ids.first { $0 != x } ?? "" }
        var defaults: [String: Cell] = [:]
        if family == .generalLinear || family.hasDesignUnits {
            for model in selectedFits {
                defaults.merge(OverlaidContour.defaultHoldingValues(for: model, in: sheet, family: family)) { first, _ in first }
            }
        }
        for field in fields {
            if field.isCategorical {
                let available = commonLevels(for: field)
                if !available.contains(where: { $0.text == held[field.id] }) {
                    let first = defaults[field.id].flatMap { available.contains($0) ? $0 : nil } ?? available.first
                    held[field.id] = first?.text
                }
            } else if held[field.id] == nil {
                if let mean = defaults[field.id]?.number {
                    held[field.id] = String(mean)
                } else if let column = sheet.columns.first(where: { $0.id == field.id }) {
                    let values = column.values.prefix(column.dataRowCount).compactMap(\.number)
                    if !values.isEmpty { held[field.id] = String(values.reduce(0, +) / Double(values.count)) }
                }
            }
        }
    }

    private func submit() {
        let ids = selectedModels.map(\.id)
        func number(_ s:String?) throws -> String {
            guard let s, let n = Double(s.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:",",with:".")), n.isFinite else {
                throw SigmaError.invalid("Введите числовые границы и фиксированные значения.")
            }
            return String(n)
        }
        func quoted(_ s:String) throws -> String {
            guard !s.contains(where:{ $0.isNewline }) else { throw SigmaError.invalid("Введите значение в одну строку.") }
            return "\"" + s.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }
        do {
            guard let xi = continuous.firstIndex(where: { $0.id == x }),
                  let yi = continuous.firstIndex(where: { $0.id == y }) else { return }
            var lines: [String]
            if modelPlot {
                let verb = mode == .surface ? "MSURFACE " : "RMCONTOUR "
                if family == .factorial {
                    lines = [verb + response, codedUnits ? "INUNIT 0" : "INUNIT 1"]
                } else {
                    guard let sheet = workspace.activeSheet, let regressionFamily,
                          let selected = selectedFits.first?.responseIdentity else { return }
                    let candidates = (workspace.project?.runs ?? []).compactMap { run in
                        regressionFamily.model(in: run).map { (run, $0.responseIdentity) }
                    }
                    guard let index = candidates.lastIndex(where: { run, identity in
                        run.worksheetID == sheet.id && run.worksheetRevision == sheet.dataRevision &&
                            (identity.id.map { $0 == response } ?? (identity.name == selected.name))
                    }) else { return }
                    lines = [verb + (try quoted("\(regressionFamily.rawValue)|\(index + 1)"))]
                    if family == .definitiveScreening { lines.append(codedUnits ? "INUNIT 0" : "INUNIT 1") }
                }
                if allPairs {
                    lines += ["ALLPAIRS", panel ? "PANEL" : "SEPARATE"]
                } else {
                    lines.append("SINGLE \(xi + 1) \(yi + 1)")
                }
                if mode == .surface {
                    if wireframe { lines.append("WIREFRAME") }
                    if !zMinimum.isEmpty || !zMaximum.isEmpty {
                        lines.append("LEVELS " + (try number(zMinimum)) + " " + (try number(zMaximum)))
                    }
                } else {
                    if family == .factorial {
                        lines += [contourFill ? "AREA" : "NOAREA", contourLines ? "CONNECT" : "NOCONNECT",
                                  designSymbols ? "SYMBOL" : "NOSYMBOL"]
                    }
                    let levelValues = levels.split(whereSeparator: \.isWhitespace)
                    if !levelValues.isEmpty {
                        lines.append("LEVELS " + (try levelValues.map { try number(String($0)) }).joined(separator: " "))
                    } else if !count.isEmpty {
                        lines.append("NLEVELS " + (try number(count)))
                    }
                }
            } else {
                lines = ["MOVERCONT " + ids.joined(separator: " "), "SINGLE \(xi + 1) \(yi + 1)"]
                if family.hasDesignUnits { lines.append(codedUnits ? "INUNIT 0" : "INUNIT 1") }
                let limits = try ids.flatMap { [try number(low[$0]), try number(high[$0])] }
                lines.append("LEVELS " + limits.joined(separator: " "))
            }
            if continuousHolds.count > 2 {
                lines.append("HOLD " + (try continuousHolds.map { field in
                    !allPairs && (field.id == x || field.id == y) ? "0" : try number(held[field.id])
                }).joined(separator: " "))
            }
            let factors = fields.filter(\.isCategorical)
            if !factors.isEmpty {
                let values = try factors.map { field in
                    if case .text? = field.levels.first { return try quoted(held[field.id] ?? "") }
                    return try number(held[field.id])
                }
                lines.append("CHOLD " + values.joined(separator:" "))
            }
            if !title.isEmpty { lines.append("TITLE " + (try quoted(title))) }
            submitted = true; issue = nil
            let action: String
            switch mode {
            case .overlaid: action = OverlaidContour.title
            case .contour: action = ContourPlot.title
            case .surface: action = ScatterPlot3D.surfaceTitle
            }
            let selectedRuns = mode == .overlaid ? Set(selectedModels.map(\.run)) : nil
            workspace.runSession(lines.joined(separator: ";\n") + ".", action: action, modelIDs: selectedRuns)
        } catch { issue = error.localizedDescription }
    }
}
