import SigmaCore
import SwiftUI

struct MeshDialog: View {
    let workspace: Workspace
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var x = "X"
    @State private var y = "Y"
    @State private var z = ""
    @State private var xLow = "-5"
    @State private var xHigh = "5"
    @State private var xCount = "11"
    @State private var yLow = "-5"
    @State private var yHigh = "5"
    @State private var yCount = "11"
    @State private var function = MeshFunction.eggCarton
    @State private var parameters = ""
    @State private var submitted = false

    private var command: String? {
        func target(_ raw: String) -> String? {
            let name = raw.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(where: \.isNewline) else { return nil }
            return name.uppercased().wholeMatch(of: #/C[0-9]+/#) != nil ? name : "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
        }
        func number(_ raw: String) -> String? {
            let value = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            return Double(value)?.isFinite == true ? value : nil
        }
        guard let xName = target(x), let yName = target(y),
              let xmin = number(xLow), let xmax = number(xHigh), let nx = Int(xCount), nx >= 2,
              let ymin = number(yLow), let ymax = number(yHigh), let ny = Int(yCount), ny >= 2 else { return nil }
        var lines = ["MESH " + xName + " " + yName, "XMESH \(xmin) \(xmax) \(nx)", "YMESH \(ymin) \(ymax) \(ny)"]
        if !z.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let zName = target(z) else { return nil }
            lines.append(function.rawValue + " " + zName)
            if !parameters.trimmingCharacters(in: .whitespaces).isEmpty {
                let fields = parameters.split(whereSeparator: \.isWhitespace)
                let values = fields.compactMap { number(String($0)) }
                guard values.count == function.defaults.count, fields.count == values.count else { return nil }
                lines.append("PARAMS " + values.joined(separator: " "))
            }
        }
        return lines.joined(separator: ";\n") + "."
    }

    private func axis(_ label: String, _ name: Binding<String>, _ low: Binding<String>, _ high: Binding<String>, _ count: Binding<String>) -> some View {
        GridRow {
            Text(label)
            TextField("", text: name).accessibilityLabel("Столбец " + label)
            TextField("", text: low).accessibilityLabel("От " + label)
            TextField("", text: high).accessibilityLabel("До " + label)
            TextField("", text: count).accessibilityLabel("Число точек " + label)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow { Text("Ось"); Text("Столбец"); Text("От"); Text("До"); Text("Число точек") }
                axis("X", $x, $xLow, $xHigh, $xCount)
                axis("Y", $y, $yLow, $yHigh, $yCount)
            }
            TextField("Сохранить Z в столбец", text: $z)
            Picker("Функция Z", selection: $function) {
                ForEach(MeshFunction.allCases, id: \.self) { Text($0.title).tag($0) }
            }.disabled(z.isEmpty)
            TextField(function == .normal ? "Параметры μ₁ σ₁ μ₂ σ₂ ρ" : (function == .hemisphere ? "Параметры A B C R" : "Параметры A B C"), text: $parameters).disabled(z.isEmpty)
            if submitted, let issue = workspace.sessionIssue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Закрыть", role: .cancel) { dismissWindow(id: "mesh-data") }
                Button("Создать") {
                    guard let command else { return }
                    submitted = true
                    workspace.runSession(command, action: "Создать сетку координат")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command == nil || workspace.activeSheet == nil || workspace.loading || workspace.sessionTask != nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onChange(of: workspace.sessionTask == nil) {
            if submitted, workspace.sessionTask == nil, workspace.sessionIssue == nil { dismissWindow(id: "mesh-data") }
        }
        .onChange(of: workspace.projectID) { dismissWindow(id: "mesh-data") }
        .onChange(of: workspace.activeSheet?.id) { dismissWindow(id: "mesh-data") }
    }
}
