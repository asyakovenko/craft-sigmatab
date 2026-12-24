import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WorksheetExternalCommandView: View {
    static let title = "Выполнить внешнюю команду"

    @Environment(\.dismiss) private var dismiss
    @State private var application: URL?
    @State private var applicationID: String?
    @State private var command = ""
    @State private var running = false
    @State private var result: String?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Self.title).font(.title2.bold())
            Form {
                LabeledContent("Приложение") {
                    HStack {
                        Button("Выбрать…", action: chooseApplication)
                        if let application {
                            Text(application.deletingPathExtension().lastPathComponent).help(application.path)
                        }
                    }
                }
                TextField("Команда AppleScript", text: $command, prompt: Text("get version"))
                    .onChange(of: command) { _, _ in
                        guard !running, applicationID != nil else { return }
                        result = nil
                        issue = nil
                    }
            }
            .disabled(running)
            if let message = issue ?? result {
                ScrollView {
                    Text(message)
                        .foregroundStyle(issue == nil ? Color.primary : Color.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 105)
            }
            HStack {
                if running { ProgressView().controlSize(.small).accessibilityLabel("Ожидание ответа приложения") }
                Spacer()
                Button("Закрыть") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                Button("Выполнить", action: execute)
                    .buttonStyle(.borderedProminent)
                    .disabled(applicationID == nil || command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || running)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        application = url
        applicationID = Bundle(url: url)?.bundleIdentifier
        result = nil
        issue = applicationID == nil ? "У приложения нет идентификатора пакета." : nil
    }

    private func execute() {
        guard let applicationID, !running else { return }
        let source: String
        do {
            source = try WorksheetExternalCommand.source(applicationID: applicationID, command: command)
        } catch {
            result = nil
            issue = error.localizedDescription
            return
        }
        running = true
        result = nil
        issue = nil
        Task {
            defer { running = false }
            do {
                let reply = try await WorksheetExternalCommand.run(source)
                result = reply.isEmpty ? "Команда выполнена." : reply
            } catch { issue = error.localizedDescription }
        }
    }
}
