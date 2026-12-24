import AppKit
import SigmaCore
import SwiftUI
import UniformTypeIdentifiers

struct ApplicationOptionsView: View {
    let initial: ApplicationPreferences
    let save: (ApplicationPreferences) throws -> Void

    enum Page: String, CaseIterable {
        case general = "Общие", text = "Импорт текста", statistics = "Описательная статистика"

        case formulas = "Формулы", printing = "Печать листа"

        var help: String {
            switch self {
            case .printing:
                "Задайте, какие подписи и линии будут видны при печати листа. В окне печати можно изменить выбор для одного задания. На печать результатов и истории эти параметры не влияют."
            case .formulas:
                "Автоматический пересчёт задаёт режим нового проекта. Чтобы изменить режим открытого проекта, выберите «Вычисления → Пересчитывать формулы автоматически». При сохранении проекта или экспорте книги пересчитываются все листы, при экспорте листа — только он. Экспорт обновляет копию, не меняя открытый проект. В режиме «Спрашивать» можно оставить текущие значения или отменить запись. Если формулу вычислить нельзя, файл не будет перезаписан."
            case .general:
                "Обозначение пропусков в буфере применяется при копировании и вырезании чисел и дат. Например, вместо * можно указать NA. Текст и пустые ячейки за пределами данных не меняются. Направление перехода по Enter задаётся при создании пустого листа. Ширина столбцов на новых листах задаётся в символах от 1 до 80. По умолчанию это 8 символов. Для дат, времени и длительностей Craft автоматически увеличивает ширину узких столбцов. Ручная настройка имеет приоритет. Перетащите границу заголовка, чтобы изменить ширину отдельного столбца. Открытые листы сохраняют свои настройки. Папка документов используется при открытии и сохранении файлов. Папка сценариев задаёт начальное расположение для Exec. Если папка сценариев пуста или недоступна, Craft предлагает папку сохранённого проекта."
            case .text:
                "Эти параметры применяются при открытии CSV, TSV, TXT и DAT. Для выгрузок WSAVE включите «Даты и кавычки Minitab». Если все значения столбца, кроме пропусков, имеют вид 15.03.2023, Craft распознает даты. Для CSV и TEXT из русской Windows дополнительно включите Windows-1251. Настройка действует на все файлы без метки в этом профиле. Для UTF-8 без метки снимите флажок. Укажите, содержит ли первая строка заголовки, какой разделитель используется между полями и как отмечены пропуски. Для CSV с десятичной запятой можно выбрать точку с запятой между полями и «Запятая» как десятичный разделитель."
            case .statistics:
                "Выберите, какие показатели будут отмечены при следующем открытии формы описательной статистики. Для отдельного расчёта выбор можно изменить в самой форме. Оставьте включённым хотя бы один показатель."
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.general
    @State private var edits = ApplicationPreferences()
    @State private var issue: String?
    @State private var showsHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Параметры").font(.title2.bold())
            Picker("Раздел", selection: $page) {
                ForEach(Page.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Form {
                switch page {
                case .printing:
                    Text("Печатать по умолчанию").font(.headline)
                    checkbox("Номера строк", option(\.printRowLabels, true))
                    checkbox("Обозначения столбцов", option(\.printColumnLabels, true))
                    checkbox("Имена столбцов", option(\.printColumnNames, true))
                    checkbox("Линии сетки", option(\.printGrid, true))
                    Text("В окне печати можно изменить выбор для одного задания.")
                        .foregroundStyle(.secondary)
                case .general:
                    folder("Папка документов", path: option(\.fileDirectory, ""))
                    folder("Папка сценариев", path: option(\.macroDirectory, ""))
                    TextField("Пропуски в буфере обмена", text: option(\.clipboardMissing, "*"))
                    Picker("Enter на новых листах", selection: option(\.enterAcross, false)) {
                        Text("Вниз по столбцу").tag(false)
                        Text("Вправо по строке").tag(true)
                    }
                    .pickerStyle(.radioGroup)
                    let width = option(\.newColumnWidth, 8)
                    Stepper("Ширина столбцов на новых листах (символов)  \(width.wrappedValue)", value: width, in: 1...80)
                case .text:
                    textOptions
                case .statistics:
                    metrics
                case .formulas:
                    checkbox("Пересчитывать формулы автоматически в новых проектах", option(\.automaticFormulas, true))
                    Picker("Перед сохранением проекта или экспортом данных", selection: option(\.formulaSavePolicy, .ask)) {
                        Text("Всегда пересчитывать").tag(ApplicationPreferences.FormulaSavePolicy.always)
                        Text("Не пересчитывать").tag(ApplicationPreferences.FormulaSavePolicy.never)
                        Text("Спрашивать").tag(ApplicationPreferences.FormulaSavePolicy.ask)
                    }
                    .pickerStyle(.radioGroup)
                    Text("Режим открытого проекта можно изменить в меню «Вычисления».")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .frame(height: 382)

            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Button("Справка") { showsHelp = true }
                    .popover(isPresented: $showsHelp, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(page.rawValue).font(.headline)
                            Text(page.help)
                            Text("«Применить» сохраняет настройки в верхнем активном профиле. При первом изменении без активного профиля Craft создаёт его.")
                        }
                        .padding().frame(width: 360)
                    }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить") {
                    do { try save(edits); dismiss() }
                    catch { issue = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 595)
    }

    private func option<Value: Equatable>(_ key: WritableKeyPath<ApplicationPreferences, Value?>,
                                          _ fallback: Value) -> Binding<Value> {
        let original = initial[keyPath: key] ?? fallback
        return Binding(get: { edits[keyPath: key] ?? original },
                       set: { edits[keyPath: key] = $0 == original ? nil : $0 })
    }

    private func folder(_ label: String, path: Binding<String>) -> some View {
        LabeledContent(label) {
            HStack {
                TextField(label, text: path).labelsHidden().accessibilityLabel(label)
                Button("Выбрать…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.prompt = "Выбрать"
                    if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
                }
                .accessibilityLabel("Выбрать \(label.lowercased())")
            }
        }
    }

    private var textOptions: some View {
        Group {
            checkbox("Даты и кавычки Minitab (WSAVE)", option(\.textImport.minitabText, false))
            checkbox("Windows-1251 для файлов без метки кодировки", option(\.textImport.windows1251WithoutBOM, false))
            checkbox("Первая строка содержит заголовки", option(\.textImport.hasHeaders, true))
            checkbox("Пропускать пустые строки", option(\.textImport.skipBlankRows, false))
            checkbox("Дополнять короткие строки пропусками", option(\.textImport.padShortRows, false))
            checkbox("Удалять лишние пробелы и непечатные символы", option(\.textImport.cleanText, false))
            checkbox("Приводить одинаковый текст к регистру первого значения", option(\.textImport.normalizeTextCase, false))
            TextField("Разделитель полей", text: option(\.textImport.field, ""), prompt: Text("Авто"))
                .accessibilityLabel("Разделитель полей")
            Picker("Кавычки для текста", selection: option(\.textImport.qualifier, .double)) {
                Text("Двойные").tag(DelimitedWorkbook.Options.Qualifier.double)
                Text("Одинарные").tag(DelimitedWorkbook.Options.Qualifier.single)
                Text("Без кавычек").tag(DelimitedWorkbook.Options.Qualifier.none)
            }
            .accessibilityLabel("Кавычки для текста")
            Picker("Десятичный разделитель", selection: option(\.textImport.decimal, .automatic)) {
                Text("Авто").tag(DelimitedWorkbook.Options.Decimal.automatic)
                Text("Системный").tag(DelimitedWorkbook.Options.Decimal.regional)
                Text("Точка").tag(DelimitedWorkbook.Options.Decimal.dot)
                Text("Запятая").tag(DelimitedWorkbook.Options.Decimal.comma)
            }
            .accessibilityLabel("Десятичный разделитель")
            TextField("Маркер числового пропуска", text: option(\.textImport.numericMissing, "*"))
                .accessibilityLabel("Маркер числового пропуска")
            TextField("Маркер текстового пропуска", text: option(\.textImport.textMissing, ""))
                .accessibilityLabel("Маркер текстового пропуска")
        }
    }

    private var metrics: some View {
        let selection = option(\.descriptiveMetrics, DescriptiveStatistics.defaults)
        return ForEach(DescriptiveStatistics.Metric.allCases, id: \.self) { metric in
            let code = StoredStatisticsDialog.optionKey(metric)
            let label = StoredStatisticsDialog.choices.first { $0.0 == code }?.1 ?? (metric == .mode ? "Мода" : metric.label)
            checkbox(label, Binding(get: { selection.wrappedValue.contains(metric) }, set: { enabled in
                var values = selection.wrappedValue
                if enabled { values.insert(metric) } else { values.remove(metric) }
                selection.wrappedValue = values
            }))
        }
    }

    private func checkbox(_ label: String, _ value: Binding<Bool>) -> some View {
        Toggle(label, isOn: value).accessibilityLabel(label)
    }
}

struct ManageProfilesView: View {
    static let instructions = """
    Выберите профиль в списке «Доступные» и нажмите «Включить». Кнопками «Выше» и «Ниже» задайте порядок активных профилей. Если параметр задан несколько раз, действует верхнее значение.

    «Выключить все» возвращает стандартные настройки и сохраняет профили в списке «Доступные». Чтобы создать профиль с текущими настройками, введите название и нажмите «Создать».

    Нажмите «Применить», чтобы сохранить изменения. «Экспорт» сразу записывает выбранный профиль в файл .sigmaprofile. «Отмена» не удаляет этот файл.
    """
    @State private var showsHelp = false
    private static let profileType = UTType(filenameExtension: "sigmaprofile") ?? .json
    let save: (PreferenceProfiles) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: PreferenceProfiles
    @State private var selected: UUID?
    @State private var name = ""
    @State private var issue: String?

    init(initial: PreferenceProfiles, save: @escaping (PreferenceProfiles) throws -> Void) {
        _draft = State(initialValue: initial)
        _selected = State(initialValue: initial.activeIDs.first ?? initial.available.first?.id)
        self.save = save
    }

    private var activeIndex: Int? { selected.flatMap { draft.activeIDs.firstIndex(of: $0) } }

    private func profileList(_ title: String, _ profiles: [PreferenceProfiles.Profile]) -> some View {
        let selection = Binding<UUID?>(
            get: { profiles.contains(where: { $0.id == selected }) ? selected : nil },
            set: { if let id = $0 { selected = id } }
        )
        return VStack(alignment: .leading) {
            Text(title).font(.headline)
            List(profiles, selection: selection) { profile in
                Text(profile.name).lineLimit(1).help(profile.name)
            }
            .listStyle(.inset)
            .accessibilityLabel(title)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Управление профилями").font(.title2.bold())
            Text("Верхний активный профиль имеет приоритет.").foregroundStyle(.secondary)
            HStack {
                profileList("Доступные", draft.available)
                VStack {
                    Button("Включить →") { if let selected { draft.activate(selected) } }
                        .disabled(selected == nil || activeIndex != nil)
                    Button("← Выключить") { if let selected { draft.deactivate(selected) } }
                        .disabled(activeIndex == nil)
                    Button("Выключить все") { draft.deactivateAll() }
                        .disabled(draft.activeIDs.isEmpty)
                }
                profileList("Активные", draft.active)
            }
            .frame(height: 210)

            HStack {
                Button("Импорт…", action: readProfile)
                Button("Экспорт…", action: writeProfile).disabled(selected == nil)
                Button("Удалить", role: .destructive) {
                    if let selected { draft.removeAvailable(selected); self.selected = nil }
                }
                .disabled(selected == nil || activeIndex != nil)
                Spacer()
                Button("Выше") { if let selected { draft.move(selected, by: -1) } }
                    .disabled(activeIndex == nil || activeIndex == 0)
                Button("Ниже") { if let selected { draft.move(selected, by: 1) } }
                    .disabled(activeIndex == nil || activeIndex == draft.activeIDs.count - 1)
            }

            HStack {
                TextField("Название профиля", text: $name)
                Button("Создать") {
                    perform {
                        selected = try draft.add(name)
                        name = ""
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Переименовать") {
                    perform {
                        if let selected { try draft.rename(selected, to: name) }
                        name = ""
                    }
                }
                .disabled(selected == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Button("Справка") { showsHelp.toggle() }
                    .popover(isPresented: $showsHelp) {
                        Text(Self.instructions).frame(width: 360).padding()
                    }
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Применить") { perform { try save(draft); dismiss() } }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 590)
    }

    private func readProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.profileType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { selected = try draft.importProfile(WorkbookReading.fileData(url)) }
    }

    private func writeProfile() {
        guard let profile = draft.profiles.first(where: { $0.id == selected }) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.profileType]
        panel.nameFieldStringValue = profile.name.replacingOccurrences(of: "/", with: "-") + ".sigmaprofile"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { try draft.exportProfile(profile.id).write(to: url, options: .atomic) }
    }

    private func perform(_ operation: () throws -> Void) {
        issue = nil
        do { try operation() }
        catch { issue = error.localizedDescription }
    }
}
