import SigmaCore
import SwiftUI

struct ProjectSecurityView: View {
    let workspace: Workspace
    let projectID: UUID
    let protection: ProjectFileProtection?

    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Защита файла").font(.title2.bold())
            Text("Изменение вступит в силу после сохранения проекта .sigmatab.")
                .foregroundStyle(.secondary)
            if protection != nil {
                SecureField("Текущий пароль", text: $current)
                    .accessibilityLabel("Текущий пароль")
            }
            SecureField("Новый пароль", text: $password, prompt: Text("До 15 символов с учётом регистра"))
                .accessibilityLabel("Новый пароль")
            SecureField("Повторите пароль", text: $confirmation)
                .accessibilityLabel("Повторите пароль")
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                if protection != nil {
                    Button("Снять пароль") { apply(remove: true) }
                        .disabled(current.isEmpty)
                }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(protection == nil ? "Установить пароль" : "Изменить пароль") { apply(remove: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || confirmation.isEmpty || (protection != nil && current.isEmpty))
            }
        }
        .padding(20)
        .frame(width: 445)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
    }

    private func apply(remove: Bool) {
        guard remove || password.utf8.elementsEqual(confirmation.utf8) else {
            issue = "Новые пароли различаются."
            return
        }
        let oldPassword = current
        let newPassword = password
        let existing = protection
        current = ""
        password = ""
        confirmation = ""
        issue = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let updated: ProjectFileProtection? = try await Task.detached(priority: .userInitiated) {
                    if let existing, try !existing.verifies(oldPassword) {
                        throw SigmaError.invalid("Неверный текущий пароль.")
                    }
                    return remove ? nil : try ProjectFileProtection(password: newPassword)
                }.value
                try workspace.setFileProtection(updated, for: projectID)
                dismiss()
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}

struct UnlockProjectView: View {
    let workspace: Workspace
    let lockedProject: Workspace.LockedProject

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var busy = false
    @State private var issue: String?
    @FocusState private var passwordFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Открыть защищённый проект").font(.title2.bold())
            Text(lockedProject.url.lastPathComponent)
            SecureField("Пароль", text: $password)
                .accessibilityLabel("Пароль")
                .focused($passwordFocused)
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Открыть", action: unlock).keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .defaultFocus($passwordFocused, true)
    }

    private func unlock() {
        let secret = password
        password = ""
        issue = nil
        busy = true
        Task {
            do {
                try await workspace.unlock(lockedProject, password: secret)
            } catch {
                issue = error.localizedDescription
                busy = false
                passwordFocused = true
            }
        }
    }
}
