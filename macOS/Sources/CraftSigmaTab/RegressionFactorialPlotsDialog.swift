import SigmaCore
import SwiftUI

struct RegressionFactorialPlotsDialog: View {
    @Bindable var workspace: Workspace
    var family: FactorialEffectsPlot.RegressionFamily = .linear
    @Environment(\.dismiss) private var dismiss
    @State private var response = ""
    @State private var variables = Set<String>()
    @State private var main = true
    @State private var interaction = true
    @State private var fullMatrix = false
    @State private var allTerms = false
    @State private var submitted = false

    private var models: [(String, PredictionFit, Int)] {
        guard let sheet = workspace.activeSheet else { return [] }
        var seen = Set<String>()
        return (workspace.project?.runs ?? []).filter { family.model(in: $0) != nil }.enumerated().reversed().compactMap { index,run in
            guard run.worksheetID == sheet.id, run.worksheetRevision == sheet.dataRevision,
                  let model = family.model(in: run),
                  let id = model.responseIdentity.id ?? sheet.columns.first(where: { $0.name == model.responseIdentity.name })?.id,
                  seen.insert(id).inserted else { return nil }
            return (id,model,index+1)
        }
    }

    var body: some View {
        let model = models.first { $0.0 == response }?.1
        let interactionAvailable = (2...15).contains(variables.count)
        Form {
            Picker("Отклик",selection:$response) {
                ForEach(models,id:\.0) { entry in Text(entry.1.responseIdentity.name).tag(entry.0) }
            }
            if models.isEmpty {
                Text(family == .generalLinear
                     ? "Подгоните общую линейную модель на активном листе."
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
            if family == .generalLinear {
                Toggle("Оба направления взаимодействий", isOn: $fullMatrix).disabled(!interaction || !interactionAvailable)
                Picker("Члены для отображения", selection: $allTerms) {
                    Text("Только члены модели").tag(false)
                    Text("Все члены").tag(true)
                }
            }
            if submitted, let issue = workspace.sessionIssue ?? workspace.error { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Построить") {
                    let ids = model?.predictors.map(\.id).filter(variables.contains) ?? []
                    guard let entry = models.first(where: { $0.0 == response }) else { return }
                    var lines = ["FACPLOT \"\(family.rawValue)|\(entry.2)\"","FACTORS " + ids.joined(separator:" ")]
                    if main { lines.append("GMAIN") }
                    if interaction && interactionAvailable { lines += ["GINT", fullMatrix ? "FULL" : "LOWER"] }
                    lines.append(allTerms ? "GALL" : "GMODEL")
                    submitted = true
                    workspace.runSession(lines.joined(separator:";\n") + ".",action:"Факторные графики")
                }.keyboardShortcut(.defaultAction)
                    .disabled(model == nil || variables.isEmpty || variables.count > 50
                              || (!main && !(interaction && interactionAvailable)) || workspace.sessionTask != nil)
            }
        }.padding(18).frame(width:440)
        .onAppear { response = models.first?.0 ?? "" }
        .onChange(of:response) { _,id in variables = Set(models.first { $0.0 == id }?.1.predictors.map(\.id) ?? []) }
        .onChange(of:workspace.sessionTask == nil) { _,done in
            if done && submitted && workspace.sessionIssue == nil && workspace.error == nil { dismiss() }
        }
    }
}
