import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ClusteringView: View {
    private enum Section: String, Identifiable {
        case dendrogram = "Дендрограмма"
        case merges = "Шаги объединения"
        case partition = "Итоговое разбиение"
        case centers = "Центроиды"

        var id: Self { self }
    }

    let result: HierarchicalClustering.Result
    let storeColumns: (([Column]) -> Void)?
    let storeMatrix: (([Column], Int) -> Void)?
    let nextMatrix: Int
    @State private var section: Section
    @State private var axis: HierarchicalClustering.Axis
    @State private var page = 0
    @State private var mergePage = 0
    @State private var exportError: String?

    init(result: HierarchicalClustering.Result, nextMatrix: Int, storeColumns: (([Column]) -> Void)?,
         storeMatrix: (([Column], Int) -> Void)?) {
        self.result = result
        self.nextMatrix = nextMatrix
        self.storeColumns = storeColumns
        self.storeMatrix = storeMatrix
        _section = State(initialValue: result.display.dendrogram ? .dendrogram : .merges)
        _axis = State(initialValue: result.display.axis)
    }

    private var sections: [Section] {
        var resultSections: [Section] = result.display.dendrogram ? [.dendrogram, .merges] : [.merges]
        if result.display.detail >= 2 {
            resultSections.append(.partition)
            if result.grandCentroid != nil { resultSections.append(.centers) }
        }
        return resultSections
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(result.linkage.rawValue) · \(result.metric?.rawValue ?? "Готовая матрица расстояний")")
                .foregroundStyle(.secondary)
            if result.standardized {
                Text("Переменные стандартизованы").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Picker("Раздел результата", selection: $section) {
                    ForEach(sections) { item in Text(item.rawValue).tag(item) }
                }
                .fixedSize()
                .accessibilityLabel("Раздел кластеризации")
                Spacer()
                if storeColumns != nil || storeMatrix != nil {
                    Menu("Записать на исходный лист") {
                        if result.mode == .observations, let storeColumns {
                            Button("Принадлежность к кластеру") { storeColumns([result.membershipColumn()]) }
                            if result.grandCentroid != nil {
                                Button("Расстояния до центроидов") { storeColumns(result.centroidDistanceColumns()) }
                            }
                        }
                        if let storeMatrix {
                            Button("Матрица расстояний в M\(nextMatrix)") { storeMatrix(result.distanceColumns(), nextMatrix) }
                        }
                    }
                    .fixedSize()
                }
            }
            switch section {
            case .dendrogram: dendrogram
            case .merges: steps
            case .partition: ClusterPartitionView(partition: result.finalPartition, table: .groups,
                                                   variablesAsMembers: result.mode == .variables)
            case .centers: ClusterPartitionView(partition: result.finalPartition, table: .centroids,
                                                 variablesAsMembers: false)
            }
        }
        .alert("Экспорт дендрограммы", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("Закрыть", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private var pageSize: Int { min(result.labels.count, result.display.perPage ?? result.labels.count) }
    private var pageCount: Int { (result.labels.count + pageSize - 1) / pageSize }

    private var dendrogram: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Ось Y", selection: $axis) {
                    ForEach(HierarchicalClustering.Axis.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }
                .fixedSize()
                Spacer()
                Button("Сохранить PNG…", action: export)
            }
            if pageCount > 1 {
                Stepper("Страница \(page + 1) из \(pageCount)", value: $page, in: 0...(pageCount - 1))
            }
            ClusterDendrogram(result: result, axis: axis, page: page, pageSize: pageSize)
                .frame(height: 370)
            if result.clusters.count > 1 {
                Text("Итоговое разбиение · \(result.clusters.count) кластеров")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var steps: some View {
        let pageSize = 75
        let pageCount = (result.merges.count + pageSize - 1) / pageSize
        return VStack(alignment: .leading, spacing: 8) {
            if pageCount > 1 {
                Stepper("Страница \(mergePage + 1) из \(pageCount)", value: $mergePage, in: 0...(pageCount - 1))
            }
            AnalysisResultsTable(header: ["Шаг", "Кластеров", "Сходство, %", "Расстояние", "Объединены", "Новый кластер", "Элементов"],
                                 rows: result.merges.dropFirst(mergePage * pageSize).prefix(pageSize).map { merge in
                let step = merge.id - result.labels.count + 1
                return [String(step), String(result.labels.count - step), number(merge.similarity), number(merge.distance),
                        "\(merge.leftCluster), \(merge.rightCluster)", String(merge.leftCluster), String(merge.size)]
            })
        }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...8)))
    }

    @MainActor
    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Дендрограмма.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let chart = ClusterDendrogram(result: result, axis: axis, page: page, pageSize: pageSize)
        guard let bytes = chart.pngData() else {
            exportError = "Не удалось сформировать изображение."
            return
        }
        do {
            try bytes.write(to: url, options: .atomic)
        } catch {
            exportError = error.localizedDescription
        }
    }
}
