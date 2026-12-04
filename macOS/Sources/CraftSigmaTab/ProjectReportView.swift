import CoreTransferable
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ReportAnalysisReference: Codable, Transferable {
    let projectID: UUID
    let runID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "app.craft.sigmatab.report-analysis", conformingTo: .data))
    }
}

struct ProjectReportView<AnalysisContent: View>: View {
    let report: SigmaProject.Report
    let project: SigmaProject
    let workspace: Workspace
    var isPrinting = false
    let analysisContent: (AnalysisRun) -> AnalysisContent

    private typealias Item = SigmaProject.Report.Item
    private enum TextFieldKind {
        case title, text(UUID?), caption(UUID)

        var label: String {
            switch self {
            case .title: "Название отчёта"
            case .text: "Текст отчёта"
            case .caption: "Подпись результата"
            }
        }
    }

    private struct TextDraft: Identifiable {
        let id = UUID()
        let field: TextFieldKind
        let text: String
    }

    @State private var draft: TextDraft?
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let zoom = workspace.zoom(for: .report(report.id))
        Group {
            if zoom == 100 {
                ScrollView { reportContent }
            } else {
                let scale = CGFloat(zoom) / 100
                GeometryReader { viewport in
                    ScrollView([.horizontal, .vertical]) {
                        reportContent
                            .frame(width: viewport.size.width)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                            .scaleEffect(scale, anchor: .topLeading)
                            .frame(width: viewport.size.width * scale, height: contentHeight * scale, alignment: .topLeading)
                    }
                }
            }
        }
        .dropDestination(for: ReportAnalysisReference.self) { references, _ in
            let valid = references.filter { reference in
                reference.projectID == workspace.projectID && project.runs.contains { $0.id == reference.runID }
            }
            guard !valid.isEmpty else { return false }
            workspace.editReport(report.id) { report in
                report.items += valid.map { .init(.analysis(runID: $0.runID, caption: "")) }
            }
            return true
        }
        .sheet(item: $draft) { draft in
            ReportTextDialog(label: draft.field.label, value: draft.text) { value in
                commitText(value, field: draft.field)
            }
        }
    }

    var reportContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(report.title).font(.system(size: 28, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if !isPrinting {
                HStack {
                    Button("Переименовать") { draft = .init(field: .title, text: report.title) }
                    Button("Добавить текст") { draft = .init(field: .text(nil), text: "") }
                    Menu("Добавить результат") {
                        ForEach(project.runs) { run in
                            Button(run.title) { appendResult(run.id) }
                        }
                    }
                    .disabled(project.runs.isEmpty)
                }
            }
            if report.items.isEmpty && !isPrinting {
                ContentUnavailableView("Отчёт пуст", systemImage: "doc.text",
                                       description: Text("Добавьте результат анализа или текст."))
            }
            ForEach(Array(report.items.enumerated()), id: \.element.id) { index, item in
                itemContent(item, at: index)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func itemContent(_ item: Item, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isPrinting {
                HStack {
                    Spacer()
                    Menu {
                        switch item.content {
                        case .text(let text):
                            Button("Изменить текст") { draft = .init(field: .text(item.id), text: text) }
                        case .analysis(_, let caption):
                            Button("Изменить подпись") { draft = .init(field: .caption(item.id), text: caption) }
                        }
                        Button("Переместить выше") { moveItem(item.id, offset: -1) }.disabled(index == 0)
                        Button("Переместить ниже") { moveItem(item.id, offset: 1) }.disabled(index == report.items.count - 1)
                        Button("Удалить из отчёта", role: .destructive) {
                            workspace.editReport(report.id) { $0.items.removeAll { $0.id == item.id } }
                        }
                    } label: {
                        Label("Действия блока", systemImage: "ellipsis.circle")
                    }
                    .labelStyle(.iconOnly)
                    .menuIndicator(.hidden)
                }
            }
            switch item.content {
            case .text(let text):
                Text(text).textSelection(.enabled)
            case .analysis(let id, let caption):
                if let run = project.runs.first(where: { $0.id == id }) {
                    analysisContent(run)
                } else {
                    Label("Исходный результат недоступен", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                if !caption.isEmpty { Text(caption).font(.callout).foregroundStyle(.secondary) }
            }
            if index < report.items.count - 1 { Divider() }
        }
    }

    private func appendResult(_ id: UUID) {
        workspace.editReport(report.id) { $0.items.append(.init(.analysis(runID: id, caption: ""))) }
    }

    private func moveItem(_ id: UUID, offset: Int) {
        workspace.editReport(report.id) { report in
            guard let index = report.items.firstIndex(where: { $0.id == id }),
                  report.items.indices.contains(index + offset) else { return }
            report.items.swapAt(index, index + offset)
        }
    }

    private func commitText(_ value: String, field: TextFieldKind) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        workspace.editReport(report.id) { report in
            switch field {
            case .title:
                if !text.isEmpty { report.title = text }
            case .text(let id):
                guard !text.isEmpty else { return }
                if let id {
                    guard let index = report.items.firstIndex(where: { $0.id == id }) else { return }
                    report.items[index].content = .text(text)
                } else {
                    report.items.append(.init(.text(text)))
                }
            case .caption(let id):
                guard let index = report.items.firstIndex(where: { $0.id == id }),
                      case .analysis(let runID, _) = report.items[index].content else { return }
                report.items[index].content = .analysis(runID: runID, caption: text)
            }
        }
    }
}

private struct ReportTextDialog: View {
    let label: String
    @State var value: String
    let apply: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(label).font(.headline)
            TextField(label, text: $value, axis: .vertical)
                .lineLimit(2...8)
                .accessibilityIdentifier("project-report-text")
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }
                Button("Применить") {
                    apply(value)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
