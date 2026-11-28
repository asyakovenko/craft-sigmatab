import SigmaCore
import SwiftUI

struct KMeansView: View {
    let result: KMeans.Result
    let storeColumns: (([Column]) -> Void)?
    @State private var section = ClusterPartitionView.Table.groups

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Кластеры — \(result.partition.clusters.count) · Наблюдения — \(result.partition.labels.count)")
                if let initial = result.initialColumn {
                    Text("Начальное разбиение · \(initial)")
                } else {
                    Text("Начальные центры · первые \(result.partition.clusters.count) строк")
                }
                if result.standardized { Text("Переменные стандартизованы") }
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            if result.detail >= 2 || storeColumns != nil {
                HStack {
                    if result.detail >= 2 {
                        Picker("Раздел результата", selection: $section) {
                            ForEach([ClusterPartitionView.Table.groups, .centroids]) { table in
                                Text(table.rawValue).tag(table)
                            }
                        }
                        .fixedSize()
                        .accessibilityLabel("Раздел K-средних")
                    }
                    Spacer()
                    if let storeColumns {
                        Menu("Записать на исходный лист") {
                            Button("Принадлежность к кластеру") {
                                storeColumns([result.partition.membershipColumn()])
                            }
                            Button("Расстояния до центроидов") {
                                storeColumns(result.partition.centroidDistanceColumns())
                            }
                            .disabled(!result.partition.canStoreCentroidDistances)
                        }
                        .fixedSize()
                    }
                }
            }
            ClusterPartitionView(partition: result.partition, table: section, variablesAsMembers: false)
        }
    }
}
