import SigmaCore
import SwiftUI

struct DetectionScaleView: View {
    let scale: MinitabProjectGraph.DetectionScale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Вероятность обнаружить эффект").font(.headline)
            GeometryReader { geometry in
                let width = max(0, geometry.size.width - 56)
                let lower = scale.divisions[0]
                let span = scale.divisions.last! - lower
                ZStack(alignment: .topLeading) {
                    ForEach(scale.divisions.indices.dropLast(), id: \.self) { i in
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.25 + 0.65 * Double(i) / Double(max(1, scale.divisions.count - 2))))
                            .frame(width: width * (scale.divisions[i + 1] - scale.divisions[i]) / span, height: 10)
                            .offset(x: 28 + width * (scale.divisions[i] - lower) / span, y: 20)
                    }
                    ForEach(scale.divisions.indices, id: \.self) { i in
                        VStack(spacing: 16) {
                            Text(verbatim: scale.probabilities[i])
                            Text(verbatim: scale.effects[i])
                        }
                        .font(.caption.monospacedDigit())
                        .frame(width: 56)
                        .offset(x: width * (scale.divisions[i] - lower) / span)
                    }
                }
            }.frame(height: 54)
            Text("Сдвиг среднего в стандартных отклонениях").font(.caption).foregroundStyle(.secondary)
            Text(verbatim: scale.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let explanation = scale.explanation, !explanation.isEmpty {
                DisclosureGroup("Условия расчёта") { Text(verbatim: explanation).textSelection(.enabled) }
            }
        }
    }
}
