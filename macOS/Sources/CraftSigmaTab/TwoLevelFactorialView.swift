import AppKit
import SigmaCore
import SwiftUI

struct TwoLevelFactorialResultView: View {
    let run: AnalysisRun
    let report: FactorialDesignReport
    let stored: [Column]?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Сохранить PNG", action: save)
            if let error { Text(error).foregroundStyle(.red) }
            if report.wholePlotGenerators != nil {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    ForEach(Array(run.metrics.enumerated()), id: \.offset) { _, metric in
                        GridRow {
                            Text(metric.name)
                            Text(metric.value.formatted()).monospacedDigit()
                        }
                    }
                }
                .textSelection(.enabled)
            }
            TwoLevelFactorialView(report: report, stored: stored)
        }
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = report.wholePlotGenerators != nil ? "SPDESIGN.png"
            : run.generalFactorialDesign == nil ? "FFDESIGN.png" : "FDESIGN.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try TwoLevelFactorialView.render(run, columns: stored).write(to: url, options: .atomic); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

struct TwoLevelFactorialView: View {
    let report: FactorialDesignReport
    let stored: [Column]?
    var export = false
    @State private var page = 0
    @State private var showAliases = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let counts = report.levelCounts {
                section("Число уровней по факторам", text: counts.map(String.init).joined(separator: "  ×  "))
            }
            if !report.generators.isEmpty {
                section("Генераторы факторов", text: report.generators.joined(separator: "   "))
            }
            if !report.blockGenerators.isEmpty {
                section("Генераторы блоков", text: report.blockGenerators.joined(separator: "   "))
            }
            if let generators = report.wholePlotGenerators, !generators.isEmpty {
                section("Генераторы целых участков", text: generators.joined(separator: "   "))
            }
            if let aliases = report.wholePlotAliases, !aliases.isEmpty {
                section("Эффекты, смешанные с целыми участками", text: aliases.joined(separator: "   "))
            }
            if !report.definingRelation.isEmpty {
                section("Определяющее соотношение", text: report.definingRelation.joined(separator: " "))
            }
            if !report.aliases.isEmpty {
                if export {
                    Text("Смешение эффектов").font(.headline)
                    aliasRows
                } else {
                    DisclosureGroup("Смешение эффектов", isExpanded: $showAliases) {
                        aliasRows.padding(.top, 5)
                    }
                }
            }
            if report.showMatrix, let matrix = report.matrix ?? stored,
               let rows = matrix.first?.values.count, rows > 0 {
                table(matrix, rows: rows)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var aliasRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(report.aliases, id: \.self) { term in
                Text(term).font(.callout.monospaced()).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(text).font(.callout.monospaced()).textSelection(.enabled)
        }
    }

    private func table(_ matrix: [Column], rows: Int) -> some View {
        let limit = 16
        let lastPage = (rows - 1) / limit
        let start = min(page, lastPage) * limit
        let end = min(rows, start + limit)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Матрица плана").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(start + 1)–\(end) из \(rows)").foregroundStyle(.secondary).monospacedDigit()
                if rows > limit && !export {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0)
                        .accessibilityLabel("Предыдущие опыты")
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(page >= lastPage)
                        .accessibilityLabel("Следующие опыты")
                }
            }
            let grid = Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        ForEach(matrix) { column in
                            Text(column.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    ForEach(start..<end, id: \.self) { index in
                        GridRow {
                            ForEach(matrix) { column in
                                Text(column.values.indices.contains(index) ? column.values[index].text : "—")
                                    .monospacedDigit()
                            }
                        }
                    }
            }
            .font(.callout)
            .textSelection(.enabled)
            .padding(10)
            if export {
                grid.frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 7))
            } else {
                ScrollView(.horizontal) { grid }
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    @MainActor static func render(_ run: AnalysisRun, columns: [Column]?) throws -> Data {
        guard let report = run.twoLevelFactorial ?? run.generalFactorialDesign else {
            throw SigmaError.invalid("Отсутствует факторный план.")
        }
        let figure = VStack(alignment: .leading, spacing: 14) {
            Text(run.title).font(.system(size: 25, weight: .semibold))
            HStack(alignment: .top, spacing: 18) {
                ForEach(Array(run.metrics.enumerated()), id: \.offset) { _, metric in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metric.name).font(.caption).foregroundStyle(.secondary)
                        Text(metric.value.formatted()).monospacedDigit()
                    }
                }
            }
            TwoLevelFactorialView(report: report, stored: columns, export: true)
        }
        .padding(22).frame(width: max(1040, CGFloat((report.matrix ?? columns)?.count ?? 0) * 85), alignment: .leading)
        .background(.white).environment(\.colorScheme, .light)
        guard let png = SessionGraphFile.raster(figure, format: .png, dpi: 144) else {
            throw SigmaError.invalid("Не удалось отобразить отчёт факторного плана.")
        }
        return png
    }
}
