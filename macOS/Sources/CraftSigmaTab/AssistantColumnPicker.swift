import SigmaCore
import SwiftUI

struct AssistantColumnPicker: View {
    let title: String
    @Binding var selection: String?
    let candidates: [Column]

    var validSelection: String? {
        guard let selection, candidates.contains(where: { $0.id == selection }) else { return nil }
        return selection
    }

    func clearInvalidSelection() {
        if selection != validSelection { selection = nil }
    }

    var body: some View {
        Picker(title, selection: Binding(get: { validSelection }, set: { selection = $0 })) {
            Text("Выберите столбец").tag(nil as String?)
            ForEach(candidates) { Text("\($0.id) · \($0.name)").tag(Optional($0.id)) }
        }
        .onChange(of: selection != validSelection, initial: true, clearInvalidSelection)
    }
}
