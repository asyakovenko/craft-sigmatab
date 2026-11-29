import SwiftUI

struct StandardizeDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var inputs = ""
    @State private var outputs = ""
    @State private var subtract = true
    @State private var divide = true
    @State private var range = false
    @State private var locations = ""
    @State private var scales = ""
    @State private var bounds = "-1 1"
    @State private var submitted = false

    var body: some View {
        Form {
            TextField("Исходные столбцы", text: $inputs, prompt: Text("C1-C2"))
            TextField("Сохранить в столбцах", text: $outputs, prompt: Text("C3-C4"))
            Picker("Преобразование", selection: $range) {
                Text("Центрирование и масштабирование").tag(false)
                Text("Приведение к диапазону").tag(true)
            }
            if range {
                TextField("Нижняя и верхняя границы", text: $bounds)
            } else {
                Toggle("Вычесть", isOn: $subtract)
                if subtract { TextField("Значения", text: $locations, prompt: Text("Среднее каждого столбца")) }
                Toggle("Разделить на", isOn: $divide)
                if divide { TextField("Масштабы", text: $scales, prompt: Text("Стандартное отклонение каждого столбца")) }
            }
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "standardize") }
                Button("Вычислить") {
                    var lines = ["CENTER " + inputs + ", " + outputs]
                    if range {
                        lines.append("MINMAX " + bounds)
                    } else {
                        if subtract { lines.append("LOCATION " + locations) }
                        if divide { lines.append("SCALE " + scales) }
                    }
                    submitted = true
                    workspace.runSession(lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ";\n") + ".", action: "Стандартизация столбцов")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(inputs.isEmpty || outputs.isEmpty || !(range || subtract || divide) ||
                          [inputs, outputs, locations, scales, bounds].contains { $0.contains(where: \.isNewline) || $0.contains(";") || $0.contains("#") } ||
                          workspace.loading || workspace.sessionTask != nil)
            }
        }.padding(20).frame(width: 540)
        .onAppear { submitted = false }
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "standardize") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "standardize") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "standardize") }
    }
}
