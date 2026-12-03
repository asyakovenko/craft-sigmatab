import SigmaCore
import SwiftUI

struct RegressionFactorialPlotsDialog: View {
    @Bindable var workspace: Workspace
    var family: FactorialEffectsPlot.RegressionFamily = .linear
    var mixedEffects = false
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var variables = Set<String>()
    @State private var main = true
    @State private var interaction = true
    @State private var fullMatrix = false
    @State private var allTerms = false
    @State private var title = ""
    @State private var submitted = false

    private struct Choice: Identifiable {
        let id: String
        let name: String
        let index: Int
        let predictors: [(id: String, name: String)]
        let terms: [String]
    }

    private var models: [Choice] {
        guard let sheet = workspace.activeSheet else { return [] }
        var seen = Set<String>()
        let candidates = (workspace.project?.runs ?? []).compactMap { run -> (AnalysisRun, String?, String, [(id: String, name: String)], [String])? in
            if mixedEffects {
                guard let fit = run.mixedPredictionModel else { return nil }
                return (run, fit.responseID, fit.response, fit.variables.map { ($0.id, $0.name) }, [])
            }
            guard let fit = family.model(in: run) else { return nil }
            let predictors = fit.predictors.map { ($0.id, $0.name) }
            let terms = family.isResponseDesign ? FactorialCubePlot.fittedTerms(in: fit).map { term in
                term.map { id in predictors.first { $0.0 == id }?.1 ?? id }.joined(separator: " × ")
            } : []
            return (run, fit.responseIdentity.id, fit.responseIdentity.name, predictors, terms)
        }
        return candidates.enumerated().reversed().compactMap { index, candidate in
            let (run, responseID, name, predictors, terms) = candidate
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let id = responseID ?? sheet.columns.first(where: { $0.name == name })?.id,
                  seen.insert(id).inserted else { return nil }
            return Choice(id: id, name: name, index: index + 1, predictors: predictors, terms: terms)
        }
    }

    var body: some View {
        let model = models.first { $0.id == response }
        let interactionAvailable = (2...15).contains(variables.count)
        Form {
            Picker("Отклик",selection:$response) {
                ForEach(models) { entry in Text(entry.name).tag(entry.id) }
            }
            if models.isEmpty {
                Text(mixedEffects ? "Подгоните модель со смешанными эффектами на активном листе." : family == .generalLinear
                     ? "Подгоните общую линейную модель на активном листе."
                     : family == .responseSurface ? "Подгоните модель поверхности отклика на активном листе."
                     : family == .definitiveScreening ? "Подгоните модель отсеивающего плана на активном листе."
                     : "Подгоните модель регрессии на активном листе.")
            }
            if let model {
                Section("Переменные на графиках") {
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(model.predictors,id:\.id) { predictor in
                                Toggle(predictor.name,isOn:Binding(get:{ variables.contains(predictor.id) },set:{ selected in
                                    if selected { variables.insert(predictor.id) } else { variables.remove(predictor.id) }
                                }))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 180)
                }
            }
            Toggle("Главные эффекты",isOn:$main)
            Toggle("Взаимодействия",isOn:$interaction).disabled(!interactionAvailable)
            if family == .generalLinear || family.isResponseDesign || mixedEffects {
                Toggle("Оба направления взаимодействий", isOn: $fullMatrix).disabled(!interaction || !interactionAvailable)
                Picker("Члены для отображения", selection: $allTerms) {
                    Text("Только члены модели").tag(false)
                    Text("Все члены").tag(true)
                }
            }
            if family.isResponseDesign {
                TextField("Заголовок графиков", text: $title)
                if let model, !model.terms.isEmpty {
                    DisclosureGroup("Члены сохранённой модели") {
                        Text(model.terms.joined(separator: ", ")).textSelection(.enabled)
                    }
                }
            }
            if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить") {
                    let ids = model?.predictors.map(\.id).filter(variables.contains) ?? []
                    guard let model else { return }
                    let source = mixedEffects ? FactorialEffectsPlot.mixedFamily : family.rawValue
                    var lines = ["FACPLOT \"\(source)|\(model.index)\"","FACTORS " + ids.joined(separator:" ")]
                    if main { lines.append("GMAIN") }
                    if interaction && interactionAvailable { lines += ["GINT", fullMatrix ? "FULL" : "LOWER"] }
                    lines.append(allTerms ? "GALL" : "GMODEL")
                    let graphTitle = title.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                    if !graphTitle.isEmpty {
                        lines.append("TITLE \"" + graphTitle.replacingOccurrences(of: "\"", with: "\"\"") + "\"")
                    }
                    submitted = true
                    workspace.runSession(lines.joined(separator:";\n") + ".",action:"Факторные графики")
                }.keyboardShortcut(.defaultAction)
                    .disabled(model == nil || variables.isEmpty || variables.count > 50
                              || (!main && !(interaction && interactionAvailable)) || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width:440)
        .onAppear { response = models.first?.id ?? "" }
        .onChange(of:response) { _,id in variables = Set(models.first { $0.id == id }?.predictors.map(\.id) ?? []) }
        .onChange(of:workspace.sessionTask == nil) { _,done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
