import SigmaCore
import SwiftUI

struct TimeSeriesPlotFields: View {
    struct Form: Codable, Equatable {
        var primaryID: String?
        var additionalSeries = Set<String>()
        var grouping = [String?](repeating: nil, count: 3)
        var panels = [String?](repeating: nil, count: 3)
        var secondary = Set<String>()
        var secondaryTitle = ""
        var useLowess = false
        var fraction = "0.5"
        var steps = "2"
        var smoothGroups = true
        var axis = TimeSeriesAxisFields.Form()
        var options: TimeSeriesPlot.Options = {
            var settings = TimeSeriesPlot.Options()
            settings.layout = .overlay
            return settings
        }()

        mutating func sanitize(for sheet: Worksheet) {
            let all = Set(sheet.columns.map(\.id))
            let values = Set(sheet.columns.filter { $0.kind != .text }.map(\.id))
            if let primaryID, !values.contains(primaryID) { self.primaryID = nil }
            additionalSeries.formIntersection(values)
            secondary.formIntersection(values)
            grouping = Self.sanitizeSlots(grouping, allowed: all)
            panels = Self.sanitizeSlots(panels, allowed: all)
            axis.sanitize(for: sheet)
        }

        private static func sanitizeSlots(_ slots: [String?], allowed: Set<String>) -> [String?] {
            var seen = Set<String>()
            return slots.map { value -> String? in
                guard let id = value, allowed.contains(id), seen.insert(id).inserted else { return nil }
                return id
            }
        }

        func run(primary: Column, in sheet: Worksheet, subset: TimeSeriesPlot.Subset?,
                 cancellation: () throws -> Void) throws -> AnalysisRun {
            guard primaryID == nil || primaryID == primary.id else {
                throw SigmaError.invalid("Выберите основной ряд повторно.")
            }
            let additional = sheet.columns.filter { $0.id != primary.id && $0.kind != .text && additionalSeries.contains($0.id) }
            func selected(_ ids: [String?]) -> [Column] {
                ids.compactMap { id in sheet.columns.first { $0.id == id } }
            }
            var settings = options
            settings.secondaryY = nil
            settings.timeAxis = try axis.axis(in: sheet)
            if settings.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.title = "График временного ряда"
            }
            let plotted = [primary] + additional
            let length = plotted.map(\.dataRowCount).max() ?? 0
            let inRange = subset.map { TimeSeriesPlot.Subset(include: $0.include, rows: $0.rows.filter { $0 <= length }) }
            settings.preserveGaps = settings.preserveGaps && inRange != nil
            if settings.layout == .overlay, plotted.count > 1 {
                let ids = plotted.map(\.id).filter { secondary.contains($0) }
                if !ids.isEmpty {
                    let title = secondaryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    settings.secondaryY = .init(columnIDs: ids, title: title.isEmpty ? nil : title)
                }
            }
            let groups = selected(grouping)
            var smoothers: [TimeSeriesPlot.Smoothing] = []
            if useLowess {
                guard let amount = Double(fraction.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
                      let count = Int(steps.trimmingCharacters(in: .whitespaces)) else {
                    throw SigmaError.invalid("Проверьте долю окна и число шагов LOWESS.")
                }
                smoothers.append(.init(options: .init(fraction: amount, steps: count), grouping: smoothGroups ? groups : []))
            }
            return try TimeSeriesPlot.build(plotted, options: settings, grouping: groups, panels: selected(panels),
                                           subset: inRange, smoothing: smoothers, cancellation: cancellation).report(in: sheet)
        }
    }

    let sheet: Worksheet
    let primaryID: String?
    @Binding var form: Form

    var body: some View {
        let additional = sheet.columns.filter { $0.id != primaryID && $0.kind != .text }
        if !additional.isEmpty {
            let count = additional.count { form.additionalSeries.contains($0.id) }
            Menu(count > 0 ? "Дополнительные ряды · \(count)" : "Добавить ряды") {
                ForEach(additional) { column in
                    Toggle(column.name, isOn: Binding(
                        get: { form.additionalSeries.contains(column.id) },
                        set: { enabled in
                            if enabled { form.additionalSeries.insert(column.id) }
                            else { form.additionalSeries.remove(column.id) }
                        }
                    ))
                }
            }
            if count > 0 {
                Picker("Размещение", selection: $form.options.layout) {
                    ForEach(TimeSeriesPlot.Layout.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
        }
        DisclosureGroup("Группы и панели") {
            columnSlots("Группа", selection: $form.grouping)
            columnSlots("Панель", selection: $form.panels)
            Toggle("Исключить строки с пропусками в группах", isOn: $form.options.omitMissingGroups)
            Toggle("Общая шкала Y", isOn: $form.options.commonY)
        }
        TimeSeriesAxisFields(sheet: sheet, form: $form.axis)
        let plotted = sheet.columns.filter { $0.kind != .text && ($0.id == primaryID || form.additionalSeries.contains($0.id)) }
        if form.options.layout == .overlay, plotted.count > 1 {
            DisclosureGroup("Правая ось Y") {
                ForEach(plotted) { column in
                    Toggle(column.name, isOn: Binding(
                        get: { form.secondary.contains(column.id) },
                        set: { enabled in
                            if enabled { form.secondary.insert(column.id) }
                            else { form.secondary.remove(column.id) }
                        }
                    ))
                }
                if plotted.contains(where: { form.secondary.contains($0.id) }) {
                    TextField("Подпись правой оси", text: $form.secondaryTitle).textFieldStyle(.roundedBorder)
                }
            }
        }
        DisclosureGroup("Сглаживание LOWESS") {
            Toggle("Добавить сглаживание", isOn: $form.useLowess)
            if form.useLowess {
                HStack {
                    Text("Доля окна")
                    TextField("Доля окна", text: $form.fraction).labelsHidden()
                }.textFieldStyle(.roundedBorder)
                HStack {
                    Text("Робастные шаги")
                    TextField("Робастные шаги", text: $form.steps).labelsHidden()
                }.textFieldStyle(.roundedBorder)
                if form.grouping.contains(where: { $0 != nil }) {
                    Toggle("Сглаживать отдельно по группам", isOn: $form.smoothGroups)
                }
            }
        }
        DisclosureGroup("Отображение") {
            Toggle("Соединять наблюдения", isOn: $form.options.connect)
            Toggle("Показывать точки", isOn: $form.options.symbols)
            Toggle("Проекции на ось времени", isOn: $form.options.project)
            Toggle("Легенда", isOn: $form.options.showLegend)
            Toggle("Горизонтальная сетка", isOn: $form.options.yGrid)
            Toggle("Вертикальная сетка", isOn: $form.options.xGrid)
            Text("Заголовок").font(.callout)
            TextField("Заголовок", text: $form.options.title).textFieldStyle(.roundedBorder)
        }
    }

    private func columnSlots(_ name: String, selection: Binding<[String?]>) -> some View {
        ForEach(selection.wrappedValue.indices, id: \.self) { index in
            Picker("\(name) \(index + 1)", selection: selection[index]) {
                Text("Выберите столбец").tag(String?.none)
                ForEach(sheet.columns.filter { column in
                    !selection.wrappedValue.indices.contains { other in
                        other != index && selection.wrappedValue[other] == column.id
                    }
                }) { column in
                    Text("\(column.id)  \(column.name)").tag(Optional(column.id))
                }
            }
        }
    }
}
