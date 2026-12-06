import SigmaCore
import SwiftUI

struct CraftHelpView: View {
    private struct Entry: Identifiable {
        let craft: String
        let minitab: String
        let craftMenu: String
        let minitabMenu: String
        let command: String
        let instructions: String

        var id: String { command }
        var title: String { "\(craft) (\(minitab))" }

        func matches(_ query: String) -> Bool {
            let searchableText = [title, craftMenu, minitabMenu, command].joined(separator: " ")
            return query.split(whereSeparator: \.isWhitespace).allSatisfy {
                searchableText.localizedStandardContains(String($0))
            }
        }
    }

    @State private var search = ""

    var body: some View {
        let entries = Self.entries.filter { $0.matches(search) }
        VStack(alignment: .leading, spacing: 0) {
            TextField("Название функции, меню или команда", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding()
            if entries.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                List(entries) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.title).font(.headline)
                        LabeledContent("Меню Craft", value: entry.craftMenu)
                        LabeledContent("Меню Minitab", value: entry.minitabMenu)
                        Text(entry.instructions)
                        Text(entry.command).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 5)
                }
                .listStyle(.plain)
            }
        }
        .frame(minWidth: 590, idealWidth: 690, minHeight: 390, idealHeight: 540)
    }

    private static let entries: [Entry] = [
        .init(craft: StoredStatisticsDialog.displayTitle, minitab: "Display Descriptive Statistics",
              craftMenu: "Статистика → Основные статистики", minitabMenu: "Stat → Basic Statistics", command: "DESCRIBE",
              instructions: "Выберите числовые столбцы. При необходимости задайте группировку и показатели отчёта."),
        .init(craft: "Гистограмма", minitab: "Histogram",
              craftMenu: "Графики → Конструктор графиков", minitabMenu: "Graph", command: "HISTOGRAM",
              instructions: "Добавьте гистограмму и назначьте числовой столбец. При необходимости укажите столбец группировки."),
        .init(craft: "Выполнить сценарий Exec", minitab: "Run an Exec", craftMenu: "Файл", minitabMenu: "File", command: "EXECUTE",
              instructions: "Откройте файл .MTB и задайте число повторов. Команды выполняются на активном листе."),
        .init(craft: CARTRegression.classificationTitle, minitab: "CART Classification",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "CTREE",
              instructions: "Выберите категориальный отклик и предикторы. Задайте критерий разбиения и способ проверки."),
        .init(craft: CARTRegression.title, minitab: "CART Regression",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "RTREE",
              instructions: "Выберите числовой отклик, предикторы и настройки построения дерева."),
        .init(craft: "Выбрать альтернативное дерево", minitab: "Select Alternative Tree",
              craftMenu: "Отчёт CART Classification", minitabMenu: "CART Classification results", command: "IECTREE",
              instructions: "Выберите число конечных узлов. Craft создаст отдельный отчёт по выбранному дереву."),
        .init(craft: "Построить модель TreeNet Classification", minitab: "Fit Model",
              craftMenu: "Прогнозная аналитика → TreeNet Classification",
              minitabMenu: "Predictive Analytics Module → TreeNet Classification", command: "BCTREE",
              instructions: "Укажите категориальный отклик, предикторы и настройки проверки модели."),
        .init(craft: "Отбор предикторов TreeNet Classification", minitab: "Discover Key Predictors",
              craftMenu: "Прогнозная аналитика → TreeNet Classification",
              minitabMenu: "Predictive Analytics Module → TreeNet Classification", command: "BCTREE …; BOTTOM.",
              instructions: "Откройте «Отбор предикторов». Задайте режим отбора и сравните качество моделей по шагам."),
        .init(craft: "Построить модель TreeNet Regression", minitab: "Fit Model",
              craftMenu: "Прогнозная аналитика → TreeNet Regression",
              minitabMenu: "Predictive Analytics Module → TreeNet Regression", command: "BRTREE",
              instructions: "Укажите числовой отклик, предикторы и настройки проверки модели."),
        .init(craft: TreeNetRegression.discoveryTitle, minitab: "Discover Key Predictors",
              craftMenu: "Прогнозная аналитика → TreeNet Regression",
              minitabMenu: "Predictive Analytics Module → TreeNet Regression", command: "BRTREE …; BOTTOM.",
              instructions: "Задайте режим исключения и число предикторов на шаг. Проверьте выбранную модель по отчёту."),
        .init(craft: RandomForestClassification.title, minitab: "Random Forests Classification",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "RCFOREST",
              instructions: "Выберите категориальный отклик, предикторы и параметры выборки и леса."),
        .init(craft: RandomForestRegression.title, minitab: "Random Forests Regression",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "RRFOREST",
              instructions: "Выберите числовой отклик, предикторы и параметры выборки и леса."),
        .init(craft: MARSRegression.title, minitab: "MARS Regression",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "MARS",
              instructions: "Выберите числовой отклик и предикторы. Задайте число базисных функций, порядок взаимодействий и способ проверки."),
    ]
}
