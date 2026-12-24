import SigmaCore
import SwiftUI

struct CraftSupportLinks: View {
    var body: some View {
        if let repository = URL(string: "https://gitverse.ru/ayakovenko/craft-sigmatab") {
            HStack {
                Text("Алексей Яковенко")
                    .textSelection(.enabled)
                Spacer(minLength: 16)
                Link("Репозиторий", destination: repository)
                Link("Issues", destination: repository.appendingPathComponent("issues"))
                Text("Почта пока не указана")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct CraftHelpView: View {
    struct Entry: Identifiable {
        let craft: String
        let minitab: String
        let craftMenu: String
        let minitabMenu: String
        let command: String
        let instructions: String
        var example: String? = nil
        var examplePage: URL? = nil
        var examplePageTitle: String? = nil

        var id: String { command }
        var title: String { minitabMenu.isEmpty ? craft : "\(craft) (\(minitab))" }

        func matchesExactly(_ query: String) -> Bool {
            if [command, craft, minitab].contains(where: { $0.localizedCaseInsensitiveCompare(query) == .orderedSame }) {
                return true
            }
            let words = query.split { $0.isWhitespace || $0 == "→" || $0 == ">" }.joined(separator: " ")
            guard !words.isEmpty else { return false }
            return [craftMenu, minitabMenu].contains { path in
                path.replacingOccurrences(of: " → ", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: "…"))
                    .localizedCaseInsensitiveCompare(words) == .orderedSame
            }
        }

        func matches(_ query: String, includeDetails: Bool = false) -> Bool {
            var searchableText = [title, minitab, craftMenu, minitabMenu, command].joined(separator: " ")
            if includeDetails { searchableText += " " + instructions + " " + (example ?? "") }
            let words = query.split { $0.isWhitespace || $0 == "→" || $0 == ">" }
            return (query.isEmpty || !words.isEmpty) && words.allSatisfy {
                searchableText.localizedStandardContains(String($0))
            }
        }
    }

    static func searchQuery(_ search: String) -> String {
        let text = search.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "…")))
        guard text.last == "." else { return text }
        let name = String(text.dropLast())
        let identifier = name.dropFirst(name.first == "%" ? 1 : 0)
        if identifier.first?.isLetter == true && identifier.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
            || entries.contains(where: { $0.command.caseInsensitiveCompare(name) == .orderedSame }) {
            return name
        }
        return text
    }

    static func matchingEntries(_ search: String) -> [Entry] {
        let query = searchQuery(search)
        if query.isEmpty { return entries }
        let exact = entries.filter { $0.matchesExactly(query) }
        if !exact.isEmpty { return exact }
        let primary = entries.filter { $0.matches(query) }
        return primary.isEmpty ? entries.filter { $0.matches(query, includeDetails: true) } : primary
    }

    @State private var search = ""

    var body: some View {
        let entries = Self.matchingEntries(search)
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
                        if !entry.minitabMenu.isEmpty {
                            LabeledContent("Меню Minitab", value: entry.minitabMenu)
                        }
                        Text(entry.instructions)
                        if entry.command != entry.craft {
                            Text(entry.command).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        if let example = entry.example {
                            Text(example).font(.system(.callout, design: .monospaced))
                        }
                        if let page = entry.examplePage {
                            Link(entry.examplePageTitle ?? "Пример и учебные данные Minitab", destination: page)
                        }
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 5)
                }
                .listStyle(.plain)
            }
            Divider()
            CraftSupportLinks().padding()
        }
        .frame(minWidth: 590, idealWidth: 690, minHeight: 390, idealHeight: 540)
    }

    private static let designMenu = "Анализ → Метод → Планирование экспериментов"
    private static let minitabFactorialMenu = "Stat → DOE → Factorial"
    private static let capabilityMenu = "Анализ → Метод → Пригодность процесса"
    private static let minitabCapabilityMenu = "Stat → Quality Tools → Capability Analysis"
    private static let minitabSixpackMenu = "Stat → Quality Tools → Capability Sixpack"

    private static func capabilityExample(_ method: String, section: String = "capability-analysis") -> URL? {
        URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/quality-and-process-improvement/capability-analysis/how-to/\(section)/\(method)/before-you-start/example/")
    }

    static var graphExamples: [(command: String, menu: String, example: String?)] {
        entries.filter { $0.minitabMenu.hasPrefix("Graph → ") && $0.command != "SYMBOL" && $0.example != nil }
            .map { ($0.command, $0.craftMenu, $0.example) }
    }

    private static let entries: [Entry] = [
        .init(craft: "Новый проект, лист и отчёт", minitab: "New Project, Worksheet, Report",
              craftMenu: "Файл → Создать", minitabMenu: "File → New", command: "File → New",
              instructions: """
              Команда RESTART из сценария Minitab в Craft не выполняется. Выберите «Файл → Создать → Проект» или нажмите ⇧⌘N, чтобы начать новую работу. Если в текущем проекте есть несохранённые изменения, программа предложит сохранить их перед закрытием.

              Выберите «Файл → Создать → Лист» или нажмите ⌘N, чтобы добавить пустой лист в текущий проект. Если проект не открыт, программа создаст новый проект с листом. Новый лист станет активным; существующие листы и отчёты сохранятся. Добавление листа в открытый проект можно отменить через меню «Правка».

              Выберите «Файл → Создать → Отчёт», чтобы добавить пустой отчёт. Чтобы сохранить проект целиком, используйте «Файл → Сохранить»; экспорт листа или проекта в формат Minitab выбирается отдельно.

              В отчёте через «Таблица или график» можно добавить отдельно графики ECDF, рассеяния с распределениями и диаграммы рассеяния по интервалам. При нескольких панелях добавляются все панели результата. Для сохранения такого отчёта используйте .sigmatab: экспорт отдельных графиков отчёта в MPX пока недоступен.
              """),
        .init(craft: "Открытие и сохранение проекта (.MPX, .MWX, .sigmatab)", minitab: "Open and Save Project",
              craftMenu: "Файл → Открыть…", minitabMenu: "File → Open", command: "File → Open",
              instructions: """
              Выберите «Файл → Открыть…» или нажмите ⌘O и укажите проект Minitab MPX, лист MWX или проект Craft SigmaTab. Перед заменой текущего проекта сохраните нужные изменения.

              Чтобы продолжить работу в Craft SigmaTab, выберите «Файл → Сохранить» или нажмите ⌘S и сохраните проект в формате .sigmatab. Он содержит книгу и сохранённые результаты проекта. Для отдельного файла используйте «Сохранить как…».

              Команды «Экспортировать лист Minitab…» и «Экспортировать проект Minitab…» создают файлы MWX и MPX соответственно. Часть ранее проверенных файлов MPX открывалась в Minitab 22.6, но полная совместимость ещё не подтверждена. Сохраняйте также .sigmatab, чтобы продолжить работу в Craft SigmaTab.
              """),
        .init(craft: "Сохранить", minitab: "Save Project",
              craftMenu: "Файл → Сохранить", minitabMenu: "File → Save Project", command: "⌘S",
              instructions: "Команда SAVE из сценария Minitab в Craft не выполняется. Для выгрузки листа из Exec используйте WSAVE. Нажмите ⌘S, чтобы сохранить книгу и результаты в проекте .sigmatab. При первом сохранении выберите имя и папку. Если открыли существующий файл .sigmatab напрямую, ⌘S обновит этот файл. Чтобы сохранить исходную версию, сначала выберите «Сохранить как…»."),
        .init(craft: "Сохранить как", minitab: "Save Project As",
              craftMenu: "Файл → Сохранить как…", minitabMenu: "File → Save Project As", command: "⇧⌘S",
              instructions: "Чтобы оставить прежнюю версию проекта, нажмите ⇧⌘S и выберите другое имя или папку для файла .sigmatab. После сохранения вы работаете с новым файлом. Следующее нажатие ⌘S запишет изменения в него."),
        .init(craft: "Открыть проект из хранилища", minitab: "Open from Repository Project",
              craftMenu: "Файл → Открыть из хранилища → Проект…", minitabMenu: "File → Open from Repository → Project", command: "File → Open from Repository → Project",
              instructions: "Сохраните изменения в текущем проекте. В боковой панели окна выберите подключённое хранилище, найдите файл .sigmatab, MPX или MPJ и нажмите «Открыть». Проект откроется как рабочая копия. Нажмите ⌘S и укажите новое имя или папку, чтобы сохранить копию отдельно от исходника."),
        .init(craft: "Открыть лист из хранилища", minitab: "Open from Repository Worksheet",
              craftMenu: "Файл → Открыть из хранилища → Лист…", minitabMenu: "File → Open from Repository → Worksheet", command: "File → Open from Repository → Worksheet",
              instructions: "Чтобы добавить лист, как при RETRIEVE или WOPEN в Minitab, воспользуйтесь меню. Эти команды в Exec не выполняются. Откройте проект, в который хотите добавить данные. В боковой панели окна выберите хранилище и откройте файл MWX, MTW, XLSX, CSV, TSV, TXT или DAT. Для книги Excel выберите листы и проверьте, содержит ли первая строка заголовки. Новые листы добавятся к существующим. Если проект ещё не открыт, Craft создаст его."),
        .init(craft: "Описание проекта", minitab: "Project Description",
              craftMenu: "Файл → Описание → Проект…", minitabMenu: "File → Description → Project", command: "File → Description → Project",
              instructions: "Укажите автора и дату. В поле «Комментарии» запишите цель анализа и источник данных для всего проекта. Нажмите «Готово» и сохраните проект. В поле «Расположение» можно проверить папку сохранённого файла."),
        .init(craft: "Описание листа", minitab: "Worksheet Description",
              craftMenu: "Файл → Описание → Лист…", minitabMenu: "File → Description → Worksheet", command: "File → Description → Worksheet",
              instructions: "Выберите лист и проверьте его имя в заголовке окна описания. Укажите автора, дату и комментарии, например единицы измерения и условия сбора данных. Нажмите «Готово» и сохраните проект. У каждого листа своё описание."),
        .init(craft: "Связанные документы", minitab: "Related Documents",
              craftMenu: "Файл → Связанные документы…", minitabMenu: "File → Related Documents", command: "File → Related Documents",
              instructions: "Нажмите «Новая ссылка». Для файла нажмите «Выбрать файл…», для веб-страницы введите адрес. Нажмите «Добавить ссылку», затем «Готово» и сохраните проект. В проекте хранится ссылка. Если документ переместили, выберите запись, укажите новый путь и нажмите «Обновить ссылку», затем «Готово»."),
        .init(craft: "Управление профилями", minitab: "Manage Profiles",
              craftMenu: "Файл → Управление профилями…", minitabMenu: "File → Manage Profiles", command: "File → Manage Profiles",
              instructions: ManageProfilesView.instructions),
        .init(craft: "Защита файла", minitab: "File Security",
              craftMenu: "Файл → Защита файла…", minitabMenu: "File → File Security", command: "File → File Security",
              instructions: "Введите новый пароль дважды и нажмите «Установить пароль». Для изменения или снятия защиты укажите текущий пароль и выберите «Изменить пароль» или «Снять пароль». Изменение вступит в силу только после сохранения проекта .sigmatab. Сохраните его через ⌘S."),
        .init(craft: "Выйти из Craft SigmaTab", minitab: "Exit",
              craftMenu: "Файл → Выйти из Craft SigmaTab", minitabMenu: "File → Exit", command: "File → Exit",
              instructions: "Команда STOP из сценария Minitab не закрывает Craft. Для выхода нажмите ⌘Q. Если в проекте остались изменения, выберите «Сохранить» перед выходом. «Отменить» вернёт вас к работе. При выборе «Продолжить без сохранения» изменения после последнего сохранения будут потеряны."),
        .init(craft: "Недавние файлы", minitab: "Recent Files",
              craftMenu: "Файл → Недавние файлы", minitabMenu: "File → Recent Files", command: "File → Recent Files",
              instructions: "Выберите файл в списке, чтобы открыть его снова. Если файл перемещён, нажмите ⌘O и укажите новое расположение. Команда «Очистить список» убирает записи из меню. Сами файлы остаются на диске."),
        .init(craft: "Сохранить текущий результат", minitab: "Save Current Output As",
              craftMenu: "Файл → Сохранить текущий результат", minitabMenu: "File → Save Current Output As", command: "File → Save Current Output As",
              instructions: """
              Выберите результат анализа в навигаторе. Если команда недоступна, убедитесь, что открыт именно результат анализа. При выборе отчёта проекта эта команда недоступна.

              Откройте «Файл → Сохранить текущий результат». Выберите RTF для работы в текстовом редакторе или HTML для просмотра в браузере. Укажите имя и папку для файла. Чтобы сохранить вместе с результатом исходные листы, сохраните также проект в формате .sigmatab.
              """),
        .init(craft: "Запрос к базе данных (ODBC)", minitab: "Query Database (ODBC)",
              craftMenu: "Файл → Запрос к базе данных (ODBC)…", minitabMenu: "File → Query Database (ODBC)", command: "ODBC",
              instructions: """
              Выберите лист, куда нужно добавить данные. Введите имя настроенного источника DSN или нажмите «Открыть файл DSN…». Для файла нужен зарегистрированный на этом Mac драйвер. При необходимости введите имя пользователя и пароль, затем нажмите «Подключиться».

              Выберите таблицу и отметьте поля в нужном порядке. Чтобы получить только часть строк, введите в поле «Условие WHERE» условие, например run >= 2 для числового поля run. Для всех строк оставьте поле пустым.

              Нажмите «Импортировать». На заполненном листе новые столбцы появятся справа в порядке выбора полей. Из каждого текстового значения Craft берёт первые 80 символов. Если нужен полный текст, сначала разделите длинные значения на несколько полей в источнике. Проверьте число строк и соответствие записей исходным данным.
              """),
        .init(craft: "Печать", minitab: "Print",
              craftMenu: "Файл → Печать…", minitabMenu: "File → Print", command: "⌘P",
              instructions: """
              Откройте нужный лист, результат анализа или отчёт проекта. Нажмите ⌘P. В списке «Что напечатать» выберите нужный объект. Для печати выполненных команд выберите «История команд».

              Для листа данных укажите, нужны ли номера строк, обозначения и имена столбцов, линии сетки. Выбор в окне печати действует для одного задания. Чтобы сохранить настройки в профиле, откройте «Файл → Параметры… → Печать листа». Нажмите «Продолжить…» и проверьте страницы в системном окне печати.
              """),
        .init(craft: "Масштаб", minitab: "Zoom",
              craftMenu: "Вид → Масштаб…", minitabMenu: "View → Zoom", command: "View → Zoom",
              instructions: "Откройте «Вид → Масштаб…». Выберите готовое значение, передвиньте ползунок или введите целое число от 50 до 400 в поле «Размер, %». Нажмите «Применить». Чтобы вернуть исходный размер, выберите 100 %."),
        .init(craft: "Поделиться листом", minitab: "MCP access",
              craftMenu: "Агенты → Поделиться листом…", minitabMenu: "", command: "describe_project · read_range",
              instructions: """
              Откройте проект и выберите лист. Для чтения видимых столбцов оставьте все флажки снятыми. Если агенту нужно выполнить одновыборочный t-тест, построить график повторных измерений или изменить ячейки, разрешите нужные действия.

              Экспорт даёт доступ ко всему проекту, включая другие листы и скрытые столбцы. Если нужна только часть данных, оставьте экспорт выключенным.

              Нажмите «Предоставить доступ». Если разрешили экспорт, выберите папку для копий. Craft скопирует настройки подключения в буфер обмена. Вставьте их только в доверенный клиент MCP. В настройках есть ключ доступа.
              """),
        .init(craft: "Копировать настройки MCP", minitab: "MCP configuration",
              craftMenu: "Агенты → Копировать настройки MCP", minitabMenu: "", command: "craft-sigmatab",
              instructions: """
              Если вы скопировали другой текст, эта команда вернёт в буфер настройки действующего подключения. Если команда недоступна, сначала выберите «Агенты → Поделиться листом…».

              Перенесите запись craft-sigmatab из mcpServers в настройки клиента. Если клиент запрашивает поля отдельно, укажите command, args и env. Не отправляйте конфигурацию в чат или в сообщение об ошибке.

              Для проверки попросите агента назвать лист и его видимые столбцы. Для дат и времени поле dateDisplay в describe_project помогает понять числа из read_range. Например, 0,5 суток означает полдень для time и длительность 12 часов для elapsedHours.
              """),
        .init(craft: "Отозвать доступ", minitab: "Revoke MCP access",
              craftMenu: "Агенты → Отозвать доступ", minitabMenu: "", command: "Отозвать доступ",
              instructions: """
              Завершите подключение, когда агент закончит работу или если ключ попал к посторонним. Старые настройки перестанут работать. Уже созданные копии проекта останутся в выбранной папке.

              Чтобы сменить лист или разрешения, выберите нужный лист и снова нажмите «Поделиться листом…». Замените настройки в клиенте.
              """),
        .init(craft: "Параметры", minitab: "Options",
              craftMenu: "Файл → Параметры…", minitabMenu: "File → Options", command: "File → Options",
              instructions: ApplicationOptionsView.Page.allCases.map { "\($0.rawValue). \($0.help)" }.joined(separator: "\n\n")
                  + "\n\n«Применить» сохраняет изменения в верхнем активном профиле. Если активного профиля нет, Craft создаёт его при первом изменении. В меню «Файл → Управление профилями…» можно изменить приоритет или перенести профиль в другую установку Craft."),
        .init(craft: "Панели инструментов, меню и сочетания клавиш", minitab: "Customize",
              craftMenu: "Вид → Настроить…", minitabMenu: "View → Customize", command: "View → Customize",
              instructions: """
              В меню «Вид → Панели инструментов» включите нужную панель. Чтобы изменить её состав, откройте «Вид → Настроить…» и выберите панель слева. Найдите команду по названию и выберите её в меню «Добавить команду». Перетащите строку за значок слева или переместите её стрелками. Кнопка с минусом убирает команду с панели. «Сбросить панель» возвращает исходный набор и порядок кнопок.

              В разделе «Меню» создайте своё меню и добавьте команды. В разделе «Клавиши» выберите команду и латинскую букву или цифру, затем нажмите «Назначить». Если клавиша занята, Craft покажет название команды. Чтобы освободить клавишу, выберите эту команду и нажмите «Удалить сочетание». Для строки «Недоступная команда» нажмите «Удалить сочетание» прямо в списке. Остальные назначения сохранятся. Нажмите «Применить». Назначенные команды появятся в меню «Мои команды». Для вызова удерживайте ⌘ и ⌥ и нажмите выбранную клавишу. «Отменить» закрывает окно без сохранения правок.
              """),
        .init(craft: "Отменить правку листа", minitab: "Undo",
              craftMenu: "Правка → Отменить правку листа", minitabMenu: "Edit → Undo", command: "⌘Z",
              instructions: "Завершите ввод в ячейке и нажмите ⌘Z. Например, после случайного удаления ячеек вернутся их значения и прежний порядок строк. Если отменили изменение связи, проверьте её состояние в разделе «Связи листа → Управление связями…»."),
        .init(craft: "Повторить правку листа", minitab: "Redo",
              craftMenu: "Правка → Повторить правку листа", minitabMenu: "Edit → Redo", command: "⇧⌘Z",
              instructions: "Чтобы вернуть только что отменённую правку, нажмите ⇧⌘Z до следующего изменения листа. Если восстановили связь с файлом, запустите её вручную в окне «Управление связями»."),
        .init(craft: "Очистить ячейки", minitab: "Clear",
              craftMenu: "Правка → Очистить ячейки", minitabMenu: "Edit → Clear", command: "Edit → Clear",
              instructions: "Выделите ячейки и нажмите Delete. Значения исчезнут, а данные ниже останутся на прежних местах. Так можно убрать ошибочный замер, сохранив соответствие с номером образца в соседнем столбце."),
        .init(craft: "Удалить ячейки", minitab: "Delete",
              craftMenu: "Правка → Удалить ячейки", minitabMenu: "Edit → Delete", command: "Edit → Delete",
              instructions: "Выделите ячейки и выберите команду в меню «Правка». Значения ниже сдвинутся вверх в выбранных столбцах. Чтобы удалить наблюдение целиком, включите в выделение все его столбцы. Если нужен пропуск без сдвига, выберите «Очистить ячейки»."),
        .init(craft: "Выделить все", minitab: "Select All",
              craftMenu: "Контекстное меню листа → Выделить все ячейки", minitabMenu: "Edit → Select All", command: "⌘A",
              instructions: "Щёлкните ячейку один раз и нажмите ⌘A. Выделятся все строки видимых столбцов листа. Для копирования нажмите ⌘C. Если курсор находится внутри поля ввода, сначала завершите редактирование."),
        .init(craft: "Изменить последний диалог", minitab: "Edit Last Dialog",
              craftMenu: "Правка → Изменить последний диалог", minitabMenu: "Edit → Edit Last Dialog", command: "⌃E",
              instructions: "Нажмите Control и E, чтобы вернуться к последнему сохранённому диалогу. Craft переключится на исходный лист. Проверьте столбцы и параметры перед повторным запуском. Команда недоступна, если проект ещё не запомнил диалог, исходный лист удалён или выполняются команды сессии."),
        .init(craft: "Навигатор", minitab: "Navigator",
              craftMenu: "Вид → Навигатор", minitabMenu: "View → Navigator", command: "View → Navigator",
              instructions: "Откройте проект и включите «Навигатор», чтобы перейти к нужному листу или результату. Снимите отметку в том же меню, чтобы освободить место для таблицы."),
        .init(craft: "Команды сессии", minitab: "Command Line/History",
              craftMenu: "Вид → Команды сессии", minitabMenu: "View → Command Line/History", command: "⌃K",
              instructions: "Выберите лист и нажмите Control и K. Чтобы повторить расчёт, нажмите запись в разделе «История команд». Команда добавится в редактор. Проверьте весь текст и имена столбцов, затем нажмите «Выполнить команды». Повторное нажатие Control и K скрывает панель."),
        .init(craft: "Данные и результаты", minitab: "Data and Output",
              craftMenu: "Вид → Данные и результаты", minitabMenu: "View → Data and Output", command: "View → Data and Output",
              instructions: "Выберите этот режим, чтобы сверять исходные строки листа с результатом анализа. Если виден только лист, выберите нужный результат в навигаторе."),
        .init(craft: "Только данные", minitab: "Data Only",
              craftMenu: "Вид → Только данные", minitabMenu: "View → Data Only", command: "View → Data Only",
              instructions: "Скройте область результатов для работы с широкой таблицей. Чтобы снова видеть расчёты рядом с листом, выберите «Вид → Данные и результаты»."),
        .init(craft: "Только результаты", minitab: "Output Only",
              craftMenu: "Вид → Только результаты", minitabMenu: "View → Output Only", command: "View → Output Only",
              instructions: "Выберите результат в навигаторе и скройте лист, чтобы увеличить область просмотра графика. Вернуть лист можно через «Вид → Данные и результаты»."),
        .init(craft: "Переместить активный результат вправо", minitab: "Move Right",
              craftMenu: "Вид → Переместить активный результат вправо", minitabMenu: "View → Move Right", command: "View → Move Right",
              instructions: "Для сравнения нужны два результата. Откройте один и выберите второй через «Вид → Открыть рядом». Новый результат появится справа. Перемещение вправо доступно, когда активный результат находится слева."),
        .init(craft: "Переместить активный результат влево", minitab: "Move Left",
              craftMenu: "Вид → Переместить активный результат влево", minitabMenu: "View → Move Left", command: "View → Move Left",
              instructions: "Откройте второй результат через «Вид → Открыть рядом». Пока он активен справа, выберите перемещение влево, чтобы поменять результаты местами. В режиме «Только данные» эта команда недоступна."),
        .init(craft: "Показать один результат", minitab: "Unsplit View",
              craftMenu: "Вид → Показать один результат", minitabMenu: "View → Unsplit View", command: "View → Unsplit View",
              instructions: "Завершите сравнение двух результатов этой командой. На экране останется активный результат. Второй сохранится в проекте, его можно снова открыть через «Вид → Открыть рядом»."),
        .init(craft: "Панели инструментов", minitab: "Toolbars",
              craftMenu: "Вид → Панели инструментов", minitabMenu: "View → Toolbars", command: "View → Toolbars",
              instructions: "Установите отметку рядом с названием нужной панели. Снимите её, чтобы скрыть панель. Для изменения состава и порядка кнопок откройте «Вид → Настроить…»."),
        .init(craft: "Найти на листе и найти далее", minitab: "Find, Find Next",
              craftMenu: "Правка → Найти на листе… / Найти далее", minitabMenu: "Edit → Find / Find Next", command: "Edit → Find",
              instructions: """
              Откройте лист и нажмите ⌘F. Введите часть значения, как оно показано в таблице, и нажмите Enter. Поиск идёт по строкам слева направо, начиная после выбранной ячейки. Скрытые столбцы пропускаются. Регистр букв не важен. Точка и звёздочка означают сами символы.

              Для следующего совпадения нажмите ⌘G. После конца листа поиск продолжится с начала. В строке поиска появится адрес найденной ячейки. Например, C2[5] означает пятую строку столбца C2. Чтобы закрыть строку поиска, нажмите Esc.
              """),
        .init(craft: "Скопировать ячейки", minitab: "Copy",
              craftMenu: "Контекстное меню таблицы → Скопировать ячейки", minitabMenu: "Edit → Copy", command: "⌘C",
              instructions: "Выделите ячейки на листе и нажмите ⌘C. При вставке в текстовый редактор столбцы разделяются табуляцией, строки — переводом строки. Если нужно обновлять данные из сохранённой книги Excel, выберите «Вставить связь»."),
        .init(craft: "Вырезать ячейки", minitab: "Cut",
              craftMenu: "Контекстное меню таблицы → Вырезать ячейки", minitabMenu: "Edit → Cut", command: "⌘X",
              instructions: "Выделите ячейки и нажмите ⌘X. Значения ниже сдвинутся вверх в выбранных столбцах. Чтобы сохранить соответствие наблюдений, выделите все столбцы одной записи. Если нужно оставить пустое место, скопируйте данные и выберите «Очистить ячейки». Если точную дату нельзя передать через буфер, Craft оставит исходные ячейки на месте."),
        .init(craft: "Вставить из буфера", minitab: "Paste",
              craftMenu: "Контекстное меню таблицы → Вставить из буфера", minitabMenu: "Edit → Paste", command: "⌘V",
              instructions: "Выберите верхнюю левую ячейку назначения и нажмите ⌘V. Чтобы повторить блок, выделите область, в которую он помещается целое число раз по высоте и ширине. Например, блок из двух строк и двух столбцов можно вставить в четыре строки и два столбца. При несовпадении размеров Craft оставит данные без изменений. Проверьте, какие значения будут заменены. Если вы скопировали из текстового столбца Craft звёздочку или строку из одних пробелов, вставка в числовой столбец или столбец дат может превратить текст в пропуск. В этом случае Craft отменит вставку всего диапазона. Чтобы сохранить текст, выберите текстовый столбец. Чтобы сначала освободить место, выделите область нужного размера и выберите «Вставить пустые ячейки со сдвигом вниз»."),
        .init(craft: "Вставить связь", minitab: "Paste Link",
              craftMenu: "Правка → Вставить связь", minitabMenu: "Edit → Paste Link", command: "Paste Link",
              instructions: """
              Сохраните книгу XLSX в Microsoft Excel для Mac и скопируйте диапазон. В Craft выберите первый столбец назначения. Для двух столбцов можно начать с C2047, но с C2048 поместится только один.
              Проверьте, что в столбцах назначения нет нужных данных. Команда «Правка → Вставить связь» заменяет их содержимое с первой строки и включает обновление. Для разового переноса выберите «Правка → Связи листа → Получить внешние данные…».
              """),
        .init(craft: "Управление связями", minitab: "Manage Links",
              craftMenu: "Правка → Связи листа → Управление связями…", minitabMenu: "Edit → Worksheet Links → Manage Links", command: "Manage Links",
              instructions: """
              В Craft связями управляют через окно, без команд DDE. В терминах Minitab добавление связи соответствует XDADD, запуск — XDACTIVATE, пауза — XDDEACTIVATE, удаление — XDREMOVE. Для удаления выберите связь и нажмите «Удалить».
              Нажмите «Создать…» и выберите файл. Если нужны первые три строки второго столбца, введите R1C2:R3C2 в поле «Диапазон». Пустые поля имени листа и диапазона означают весь первый лист. Укажите начальный столбец назначения.
              «Заменить содержимое» заново заполняет столбцы. В режиме «Дописать в конец» при изменении значений Craft добавляет весь выбранный диапазон. Если исправить одну ячейку из трёх, добавятся все три строки. Две из них повторятся.
              Чтобы проверить настройки до первого обновления, снимите флажок «Запустить после сохранения». Нажмите «Сохранить связь». В списке выберите связь и нажмите «Запустить». Кнопка «Приостановить» остановит обновления и сохранит настройки.
              Если во время чтения файла вы изменили данные в столбцах для замены, Craft приостановит связь, чтобы сохранить ваши правки. После открытия проекта или отмены изменения связи проверьте её состояние. Если указано «Ожидает запуска», проверьте диапазон и нажмите «Запустить», когда будете готовы обновить данные.
              """),
        .init(craft: "Получить внешние данные", minitab: "Get External Data",
              craftMenu: "Правка → Связи листа → Получить внешние данные…", minitabMenu: "Edit → Worksheet Links → Get External Data", command: "Get External Data",
              instructions: "Для разового запроса данных вместо XDGET используйте этот диалог. Для разового переноса выберите файл и лист источника. Оставьте диапазон пустым для всего листа или введите R2C1:R5C3 для строк 2–5 и столбцов C1–C3. Если указать начальный столбец C4, данные попадут в C4–C6. «Заменить содержимое» заполнит столбцы заново. «Дописать в конец» добавит данные после последней записи каждого столбца. Если длины столбцов различаются, строки могут не совпасть. Проверьте выбор и нажмите «Перенести»."),
        .init(craft: "Вставить пустые ячейки со сдвигом вниз", minitab: "Insert Cell",
              craftMenu: "Панель «Лист» или контекстное меню таблицы", minitabMenu: "Insert Cell", command: "Insert Cell",
              instructions: """
              Выделите прямоугольник ячеек и выберите «Вставить пустые ячейки со сдвигом вниз». Если выделены две строки в C2, данные в C2 сдвинутся на две позиции. Значения в других столбцах останутся на своих строках. Это может нарушить соответствие наблюдений между столбцами. Чтобы сдвинуть наблюдения целиком, используйте «Вставить строки».

              Для переноса скопированных данных выберите «Вставить из буфера». Чтобы убрать значения без сдвига, выберите «Очистить ячейки».
              """),
        .init(craft: "Вставить столбец и переместить столбцы", minitab: "Insert Column, Move Columns",
              craftMenu: "Правка листа → Вставить столбец… / Переместить столбцы…", minitabMenu: "Insert Column / Move Columns", command: "Move Columns",
              instructions: """
              Чтобы вставить столбец, введите название, выберите тип данных и укажите в поле «Поместить перед» соседний столбец справа. Для добавления после всех столбцов выберите «В конец листа».

              Чтобы перенести несколько столбцов, выберите их в окне «Переместить столбцы», удерживая ⌘. Укажите место назначения и нажмите «Переместить». Столбцы сохраняют взаимный порядок и номера. Например, если перенести C3 перед C1, формула со ссылкой на C3 по-прежнему использует данные C3.
              """),
        .init(craft: "Назначить формулу столбцу", minitab: "Assign Formula To Column",
              craftMenu: "Вычисления → Назначить формулу столбцу…", minitabMenu: "Assign Formula To Column", command: "FORMULA",
              instructions: """
              Например, чтобы удвоить значения C1, укажите свободный столбец C2 в поле «Куда сохранить», введите C1 * 2 в поле «Выражение» и нажмите «Назначить». При автоматическом пересчёте изменение C1 обновит результат в C2.

              Для разового вычисления откройте «Вычисления → Калькулятор…» и оставьте «Назначить формулу» выключенным. Перед ручной правкой вычисляемого столбца выберите «Правка листа → Снять формулу» и его номер.
              """, example: "FORMULA C2 = C1 * 2"),
        .init(craft: "Оптимизатор отклика для поверхности отклика", minitab: "Response Optimizer",
              craftMenu: "Статистика → Планирование экспериментов → Поверхности отклика → Оптимизация отклика…",
              minitabMenu: "Stat → DOE → Response Surface → Response Optimizer", command: "Response Surface → Response Optimizer",
              instructions: """
              Сначала выполните анализ поверхности отклика на активном листе. Если после анализа изменились данные и модель исчезла из списка, повторите анализ. При наличии числовых и бинарных моделей выберите тип отклика.

              Отметьте нужные отклики, задайте цель и допустимые границы. Проверьте диапазоны факторов в натуральных единицах. Чтобы зафиксировать непрерывный фактор, введите одно и то же значение в поля «От» и «До». Для категориального фактора выберите уровень или оставьте все уровни. Нажмите «Найти решение» и проверьте прогноз по каждому отклику.
              """),
        .init(craft: "Справка Craft SigmaTab", minitab: "Help",
              craftMenu: "Справка → Справка Craft SigmaTab", minitabMenu: "Help → Help", command: "Shift+F1",
              instructions: "Чтобы открыть справку из панели команд или сценария Exec, введите «HELP.» без аргументов. В поиске укажите название функции на русском или английском, путь меню или имя команды с точкой или без неё. Например, запрос «Graph → Probability Plot» найдёт статью о вероятностном графике. Если поиск по названиям ничего не нашёл, Craft проверит текст инструкций и примеров. Очистите поле, чтобы увидеть все статьи."),
        .init(craft: "Проверить обновления", minitab: "Check for Updates",
              craftMenu: "Справка → Проверить обновления…", minitabMenu: "Help → Check for Updates", command: "Help → Check for Updates",
              instructions: "Craft проверит каталог выпусков на GitHub и покажет установленную версию. Если доступно обновление, нажмите «Открыть страницу выпуска», чтобы прочитать описание и выбрать файл. Сама проверка ничего не устанавливает. Если каталог недоступен, проверьте подключение и повторите попытку позже."),
        .init(craft: "О приложении «Craft SigmaTab»", minitab: "About Minitab",
              craftMenu: "Справка → О приложении «Craft SigmaTab»", minitabMenu: "Help → About Minitab", command: "Help → About Minitab",
              instructions: "Здесь указана версия установленного приложения. Чтобы сообщить об ошибке, запишите версию, выберите «Справка → Сообщить о проблеме» и откройте Issues. Укажите шаги, ожидаемый и фактический результат. Для примера используйте данные без личной и конфиденциальной информации."),
        .init(craft: "Анализ измерительных систем (MSA)", minitab: "Measurement Systems Analysis (MSA)",
              craftMenu: "Помощник → Анализ измерительных систем (MSA)…", minitabMenu: "Assistant → Measurement Systems Analysis (MSA)", command: "Assistant → Measurement Systems Analysis (MSA)",
              instructions: "Для сбора данных выберите «Создать лист Gage R&R» и нажмите «Создать лист». Если измерения уже записаны, выберите «Перекрёстное исследование Gage R&R». Укажите столбцы «Деталь», «Оператор» и «Измерение», затем нажмите «Рассчитать». Для оценок по категориям используйте «Анализ атрибутивных оценок». Если подходят несколько столбцов, выберите нужный по номеру C и названию."),
        .init(craft: "Анализ пригодности процесса", minitab: "Capability Analysis",
              craftMenu: "Помощник → Анализ пригодности процесса…", minitabMenu: "Assistant → Capability Analysis", command: "Assistant → Capability Analysis",
              instructions: "Для непрерывных данных выберите «Полный анализ», укажите измерения, способ формирования подгрупп и границы допуска из спецификации. Нажмите «Рассчитать». Если считаете брак, различайте процент дефектных изделий и число дефектов на единицу. У одного изделия может быть несколько дефектов."),
        .init(craft: "Графический анализ", minitab: "Graphical Analysis",
              craftMenu: "Помощник → Графический анализ…", minitabMenu: "Assistant → Graphical Analysis", command: "Assistant → Graphical Analysis",
              instructions: "Чтобы проверить связь двух величин, выберите диаграмму рассеяния. В поле «Отклик Y» укажите измеряемую величину, в поле «Предиктор X» — возможный фактор. В одной строке должны находиться значения X и Y для одного наблюдения. Нажмите «Построить». Для итоговых значений укажите названия категорий отдельно от числовых значений. В примере C1 содержит категории, а C2 — высоты столбцов. Для круговой диаграммы используйте XPIECHART, для диаграммы Парето — XPARETO.",
              example: "XCHART C2;\n  NAMES C1."),
        .init(craft: "Проверка гипотез", minitab: "Hypothesis Tests",
              craftMenu: "Помощник → Проверка гипотез…", minitabMenu: "Assistant → Hypothesis Tests", command: "Assistant → Hypothesis Tests",
              instructions: "Для сравнения среднего с заданной величиной выберите «Одновыборочный t-тест» и задайте целевое значение. Для двух измерений на одних и тех же образцах выберите «Парный t-тест» и проверьте соответствие строк. Укажите альтернативную гипотезу и уровень значимости до расчёта. Нажмите «Рассчитать». Для критерия независимости χ² введите частоты вручную или выберите их на листе. В примере у первой группы 30 и 70 наблюдений, у второй — 55 и 45. Команда читает таблицу по столбцам.",
              example: "XACHISQUARE 30 55 70 45;\n  NXVALUES 2;\n  NYVALUES 2."),
        .init(craft: "Регрессия", minitab: "Regression",
              craftMenu: "Помощник → Регрессия…", minitabMenu: "Assistant → Regression", command: "Assistant → Regression",
              instructions: "В режиме «Простая регрессия» укажите числовой столбец «Отклик Y» и другой столбец «Предиктор X». Для нескольких факторов выберите «Множественная регрессия» и отметьте непрерывные предикторы. Если фактор задаёт группы, укажите его отдельно как категориальный. Нажмите «Рассчитать». Пример строит прямую для Y из C1 и X из C2. Если дополнительное сравнение с квадратичной моделью невозможно, причину ищите в карте проверки. Для множественной регрессии используйте XMREGRESSION.",
              example: "XREGRESSION;\n  RESPONSE C1;\n  CONTINUOUS C2;\n  LINEAR."),
        .init(craft: "Создать план", minitab: "Plan and Create",
              craftMenu: "Помощник → Планирование экспериментов → Создать план…", minitabMenu: "Assistant → DOE → Plan and Create", command: "Assistant → DOE → Plan and Create",
              instructions: "Выберите тип плана, введите название отклика и задайте число факторов. Для каждого фактора укажите название, тип и оба уровня. Проверьте единицы измерения и нажмите «Создать план». После проведения опытов запишите отклик в строках соответствующих опытов. Для отсеивающего плана XPBDES задайте от 6 до 15 факторов, для XFFDES — от 2 до 5. Пример создаёт план на 11 опытов с двумя факторами. Заполните столбец Y в C7 перед анализом.",
              example: "XFFDES 2;\n  FNAMES 'A' 'B';\n  LEVELS -1 1 -1 1;\n  RNAME 'Y';\n  REPS 2."),
        .init(craft: "Анализ и интерпретация", minitab: "Analyze and Interpret",
              craftMenu: "Помощник → Планирование экспериментов → Анализ и интерпретация…", minitabMenu: "Assistant → DOE → Analyze and Interpret", command: "Assistant → DOE → Analyze and Interpret",
              instructions: "Откройте лист плана с измеренными значениями. В поле «Действие» выберите модель, в поле «Отклик» — столбец результатов опытов. Нажмите «Рассчитать». Если нужны дополнительные опыты для оценки кривизны, выберите соответствующее действие и нажмите «Добавить опыты». Новые строки нужно заполнить по результатам измерений. Craft автоматически выбирает отклик, если среди числовых столбцов вне плана заполнен только один. При нескольких откликах выберите нужный по номеру и имени. В сценарии укажите его после RESPONSE. Пример для двухуровневого плана использует Y из C7. Для отсеивающей модели нужна команда XPBFACT, для квадратичной — XRSREG. Команда XMFDES добавляет опыты для оценки кривизны.",
              example: "XFFACT;\n  RESPONSE C7."),
        .init(craft: "Сравнение пригодности до и после", minitab: "Before/After Capability Analysis",
              craftMenu: "Помощник → Сравнение пригодности до и после…", minitabMenu: "Assistant → Before/After Capability Analysis", command: "Assistant → Before/After Capability Analysis",
              instructions: "Выберите один сценарий для обоих этапов. Заполните разделы «До» и «После» и проверьте, что данные измерены в одинаковых единицах. Для сравнения измерений задайте общие границы допуска. Нажмите «Рассчитать», чтобы сравнить оба этапа в одном отчёте."),
        .init(craft: "Контрольные карты до и после", minitab: "Before/After Control Charts",
              craftMenu: "Помощник → Контрольные карты до и после…", minitabMenu: "Assistant → Before/After Control Charts", command: "Assistant → Before/After Control Charts",
              instructions: "Выберите контрольную карту и расположение данных. Если оба этапа записаны подряд, выберите «Один столбец и метки этапов», укажите данные и столбец этапов. Если у каждого этапа свой столбец, выберите «Отдельные столбцы». Сохраните порядок наблюдений во времени и нажмите «Рассчитать»."),
        .init(craft: "Контрольные карты процесса", minitab: "Control Charts",
              craftMenu: "Помощник → Контрольные карты процесса…", minitabMenu: "Assistant → Control Charts", command: "Assistant → Control Charts",
              instructions: "Для отдельных последовательных измерений выберите I-MR. Для карт X̄-R и X̄-S укажите, как организованы подгруппы. Если измерения идут в одном столбце, задайте размер подгруппы или выберите столбец подгрупп. Проверьте настройку контрольных границ и нажмите «Рассчитать»."),
        .init(craft: "Конструктор графиков", minitab: "Graph Builder",
              craftMenu: "Графики → Конструктор графиков…", minitabMenu: "Graph → Graph Builder", command: "Graph → Graph Builder",
              instructions: "В поле «Тип графика» выберите, например, «Гистограмма». Перетащите числовой столбец из списка в поле графика. Дождитесь предварительного просмотра, проверьте выбранные данные и нажмите «Создать график». Для выбора другого типа вернитесь в «Галерею»."),
        .init(craft: WorkspaceAnalysisMethod.empiricalCDF.rawValue, minitab: "Empirical CDF",
              craftMenu: "Графики → Эмпирическая функция распределения… или Анализ → Метод → Графики → Эмпирическая функция распределения",
              minitabMenu: "Graph → Empirical CDF", command: "ECDF",
              instructions: """
              Выберите один или несколько числовых столбцов или столбцов даты и времени. По оси X откладываются значения, по оси Y — накопленная доля наблюдений не больше соответствующего значения. Для сравнения можно указать до трёх столбцов группировки, частоты, панели или совместить переменные. Для общей оси совмещаемые переменные должны иметь одинаковый тип даты и времени либо быть числовыми. Если форматы даты различаются, Craft использует формат первого столбца. Шкала Y переключается между процентами и вероятностью.

              По умолчанию включена подгонка нормального распределения; выберите «Без подгонки», если нужна только эмпирическая кривая. В исторических параметрах нормального распределения можно оставить оба поля пустыми, задать положительное стандартное отклонение отдельно или указать оба параметра. Заданное среднее без стандартного отклонения пока не поддерживается. Для других семейств отдельные комбинации исторических параметров также могут быть недоступны.

              При включённой подгонке можно добавить линии для процентилей и значений X. Наведите указатель на фактическую точку ECDF, чтобы увидеть её значение и накопленную долю. В форме также доступны отбор строк, настройки осей и опорные линии. После изменения выделения листа проверьте, какие строки используются для анализа; сохранённый набор можно восстановить или заменить текущим.

              Из проекта Minitab можно открыть сохранённую ECDF с нормальной подгонкой и процентной шкалой для поддерживаемых однопанельных графиков. Craft показывает сохранённый отбор, ступени и кривую. Чтобы построить график на изменённом листе, запустите анализ снова.

              Чтобы добавить график в отчёт, откройте «Таблица или график», выберите результат и нажмите «График результата». Сохраните проект как .sigmatab: экспорт отчёта с таким отдельным графиком в MPX пока недоступен, а для открытия проекта нужна версия Craft с поддержкой этого элемента. Совпадение всех настроек и оформления с Minitab ещё проверяется.
              """,
              example: "ECDF C1;\n  CONNECT C2.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/empirical-cdf-plot/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.distributionPlot.rawValue, minitab: "Probability Distribution Plot",
              craftMenu: "Графики → График распределения вероятностей…",
              minitabMenu: "Graph → Probability Distribution Plot", command: "DPLOT",
              instructions: """
              Выберите распределение и его параметры. Для дискретного распределения из таблицы укажите столбцы значений и вероятностей. Для сравнения добавьте второе распределение и выберите общий график или два отдельных.

              Выберите заштрихованную область. Для области между границами поля «Накопленная вероятность 1» и «Накопленная вероятность 2» задают доли слева от нижней и верхней границ. Значения 0,1 и 0,8 выделяют область с вероятностью 0,7. При вводе по X укажите обе координаты.

              В командах DPLOT с SHADE 4 и SHTYPE 1 после SHVALUE указываются вероятности исключённых левого и правого хвостов. В примере они равны 0,1 и 0,2. Для SHTYPE 2 укажите две координаты. При SHADE 3 и SHTYPE 1 одно значение задаёт суммарную вероятность обоих равных хвостов.

              Если в проекте Minitab сохранён график одной непрерывной кривой, Craft открывает его вместе с границами и подписями заливки. Для дискретных распределений Craft показывает сохранённые столбцы. Если Minitab обрезал дальний хвост, за пределами сохранённой шкалы столбцов не будет. Для расчёта по новым параметрам запустите график заново.
              """,
              example: "DPLOT;\n  DISTRIBUTION;\n  NORMAL 0 1;\n  SHADE 4;\n  SHTYPE 1;\n  SHVALUE 0.1 0.2."),
        .init(craft: "Контурный график", minitab: "Contour Plot",
              craftMenu: "Графики → Контурный график…", minitabMenu: "Graph → Contour Plot", command: "CONTOURPLOT",
              instructions: """
              Укажите числовой отклик Z и столбцы координат X и Y. В команде порядок столбцов Z, Y, X. Цветные полосы и изолинии показывают, как меняется Z. Щёлкните внутри графика, чтобы прочитать координаты и интерполированное значение.

              При автоматическом выборе границы подбираются по диапазону Z. Например, для диапазона от 7 до 19 график использует уровни 8, 10, 12, 14, 16 и 18. LEVELS задаёт значения вручную, NLEVELS задаёт их количество.
              """,
              example: "CONTOURPLOT C3*C2*C1;\n  LEVELS 8 10 12 14 16 18;\n  AREA."),
        .init(craft: "Диаграмма рассеяния", minitab: "Scatterplot",
              craftMenu: "Графики → Диаграмма рассеяния… или Анализ → Метод → Графики → Диаграмма рассеяния",
              minitabMenu: "Graph → Scatterplot", command: "PLOT",
              instructions: """
              Укажите X и Y. Каждая точка соответствует полной паре значений в одной строке. Строки с пропуском X или Y не отображаются. При необходимости задайте группы и включите линию регрессии. Инспектор принимает до трёх столбцов группировки; конструктор — один.

              В разделе «Символы точек» можно указать коды формы, цвета и размера: одно значение для всех точек, несколько значений по порядку строк либо групп или числовой столбец. Пустое поле оставляет стандартное оформление. Например, форма 2 — плюс, 3 — крест; цвет 25 — красный, 74 — синий. Подробнее найдите в этой справке «Символы точек».

              В отчёте можно выделить точки и связанные строки. Сохраните проект как .sigmatab, чтобы продолжить работу в Craft; открытие экспортированного графика MPX в Minitab пока не подтверждено.
              """,
              example: "PLOT C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74;\n  REGRESS C4.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/scatterplot/before-you-start/example-of-a-scatterplot-with-regression-and-groups/")),
        .init(craft: WorkspaceAnalysisMethod.binnedScatterPlot.rawValue, minitab: "Binned Scatterplot",
              craftMenu: "Графики → Рассеяние с интервалами… или Анализ → Метод → Графики → Диаграмма рассеяния по интервалам",
              minitabMenu: "Graph → Binned Scatterplot", command: "NPLOT",
              instructions: """
              Укажите числовые столбцы X и Y. Craft делит плоскость на прямоугольные ячейки. Цвет каждой ячейки по умолчанию показывает число попавших в неё наблюдений. Если указать третий числовой столбец, цвет показывает среднее по этому столбцу внутри ячейки.

              В конструкторе можно добавить несколько пар Y и X, выбрать сочетания переменных и просмотреть отдельные панели. Для сравнения включите «Общая цветовая шкала». Сохраните проект в .sigmatab, чтобы снова открыть отчёт вместе с данными и настройками.
              """,
              example: "NPLOT C2*C1;\n  BINNED;\n  MEAN C3."),
        .init(craft: "Стебель и листья", minitab: "Stem-and-Leaf",
              craftMenu: "Графики → Стебель и листья…", minitabMenu: "Graph → Stem-and-Leaf", command: "STEM-AND-LEAF",
              instructions: "В поле «Измерения» выберите числовой столбец C1. Для сравнения групп укажите C2 в поле «По группам». Чтобы изменить детализацию, задайте «Шаг между строками». Сначала посмотрите разряд листа в отчёте, затем соедините стебель с каждой цифрой справа.",
              example: "STEM-AND-LEAF C1."),
        .init(craft: "Вероятностный график", minitab: "Probability Plot",
              craftMenu: "Графики → Вероятностный график…", minitabMenu: "Graph → Probability Plot", command: "PPLOT",
              instructions: "Поместите C1 в «Измерения» и выберите распределение для сравнения. Для нормального распределения посмотрите, насколько близко точки лежат к прямой. Систематическое отклонение на концах может указывать на различие в хвостах распределения.",
              example: "PPLOT C1."),
        .init(craft: "Диаграмма размаха", minitab: "Boxplot",
              craftMenu: "Графики → Диаграмма размаха…", minitabMenu: "Graph → Boxplot", command: "BOXPLOT",
              instructions: "Поместите числовой столбец C1 в «Измерения», а столбец групп C2 в «Группировка». Сравните медианы и высоту прямоугольников. В каждом прямоугольнике заключена центральная половина данных. Прежде чем исключать отдельные точки за усами, проверьте исходные наблюдения.",
              example: "BOXPLOT C1 * C2."),
        .init(craft: "Интервальный график", minitab: "Interval Plot",
              craftMenu: "Графики → Интервальный график…", minitabMenu: "Graph → Interval Plot", command: "INTPLOT",
              instructions: "Укажите C1 в поле «Измерения» и C2 в поле «Группировка». Задайте «Уровень доверия» в процентах, например 95. Интервалы показывают неопределённость оценки среднего каждой группы. Для проверки разности средних используйте отдельный статистический тест.",
              example: "INTPLOT C1 * C2."),
        .init(craft: "График отдельных значений", minitab: "Individual Value Plot",
              craftMenu: "Графики → График отдельных значений…", minitabMenu: "Graph → Individual Value Plot", command: "INDPLOT",
              instructions: "Поместите измерения в C1, а названия групп в C2. Выберите их в полях «Измерения» и «Группировка». Каждая точка соответствует наблюдению. Сравните разброс внутри групп и проверьте значения, которые выделяются на общем фоне.",
              example: "INDPLOT C1 * C2."),
        .init(craft: "Линейный график", minitab: "Line Plot",
              craftMenu: "Графики → Линейный график…", minitabMenu: "Graph → Line Plot", command: "LPLOT",
              instructions: "Выберите C1 в поле «Измерения», C2 в поле «Категория» и среднее в поле «Показатель». Каждая точка покажет среднее C1 для одной категории C2. Чтобы сравнить несколько линий, добавьте столбец в поле «Группировка».",
              example: "LPLOT MEAN(C1) * C2."),
        .init(craft: "Параллельные координаты", minitab: "Parallel Coordinates Plot",
              craftMenu: "Графики → Параллельные координаты…", minitabMenu: "Graph → Parallel Coordinates Plot", command: "PARPLOT",
              instructions: "Добавьте C1 и C3 в поле «Измерения» в нужном порядке. Каждая линия соединяет значения одной строки на соседних осях. Перед сравнением профилей проверьте масштаб каждой оси.",
              example: "PARPLOT C1 C3."),
        .init(craft: "Столбчатая диаграмма", minitab: "Bar Chart",
              craftMenu: "Графики → Столбчатая диаграмма…", minitabMenu: "Graph → Bar Chart", command: "NCHART",
              instructions: "Выберите C2 в поле «Категория». Чтобы посчитать наблюдения каждой категории, оставьте «Сводные значения» пустыми. Если нужны средние, добавьте числовой столбец в «Сводные значения» и выберите среднее в поле «Показатель».",
              example: "NCHART C2."),
        .init(craft: "Тепловая карта", minitab: "Heatmap",
              craftMenu: "Графики → Тепловая карта…", minitabMenu: "Graph → Heatmap", command: "HMAP",
              instructions: "Для подсчёта сочетаний выберите C4 в поле «Категория строк» и C2 в поле «Категория». Оставьте «Сводные значения» пустыми. Цвет каждой ячейки покажет частоту сочетания. Чтобы сравнить средние, добавьте столбец измерений и выберите соответствующий показатель.",
              example: "HMAP;\n  RVARIABLE C4;\n  CVARIABLE C2."),
        .init(craft: "Круговая диаграмма", minitab: "Pie Chart",
              craftMenu: "Графики → Круговая диаграмма…", minitabMenu: "Graph → Pie Chart", command: "PIECHART",
              instructions: "Выберите C2 в поле «Категория». Для долей по числу наблюдений оставьте «Сводные значения» пустыми. Если каждая строка уже содержит итог по категории, укажите столбец итогов в поле «Сводные значения».",
              example: "PIECHART C2."),
        .init(craft: "Временной ряд", minitab: "Time Series Plot",
              craftMenu: "Графики → Временной ряд…", minitabMenu: "Graph → Time Series Plot", command: "TSPLOT",
              instructions: "Расположите наблюдения в хронологическом порядке и выберите C1 в поле «Измерения». Без меток времени по горизонтали показан порядковый номер наблюдения. Чтобы подписать ось датами, укажите соответствующий столбец в поле «Метки времени».",
              example: "TSPLOT C1."),
        .init(craft: "Диаграмма с областями", minitab: "Area Graph",
              craftMenu: "Графики → Диаграмма с областями…", minitabMenu: "Graph → Area Graph", command: "ARGRAPH",
              instructions: "Добавьте C1 и C3 в поле «Измерения». Проверьте порядок строк и единицы измерения обоих столбцов. При сравнении вкладов смотрите на толщину каждого слоя. Верхняя граница показывает общий итог.",
              example: "ARGRAPH C1 C3."),
        .init(craft: "Матрица рассеяния", minitab: "Matrix Plot",
              craftMenu: "Графики → Матрица рассеяния…", minitabMenu: "Graph → Matrix Plot", command: "MATRIXPLOT",
              instructions: "Выберите от 2 до 20 числовых столбцов в поле «Измерения». Для каждой пары найдите диаграмму на пересечении строки и столбца. Сравните форму облаков точек и проверьте наблюдения, которые выделяются сразу на нескольких графиках.",
              example: "MATRIXPLOT C1 C2 C3."),
        .init(craft: "Коррелограмма", minitab: "Correlogram",
              craftMenu: "Графики → Коррелограмма…", minitabMenu: "Graph → Correlogram", command: "GCORRELATION",
              instructions: "Добавьте от 2 до 30 числовых столбцов в поле «Измерения». Сравните знак и величину коэффициентов корреляции. Для интересующей пары откройте «Матрица рассеяния» и проверьте, влияют ли отдельные точки на видимую связь.",
              example: "GCORRELATION C1 C2 C3."),
        .init(craft: "Пузырьковая диаграмма", minitab: "Bubble Plot",
              craftMenu: "Графики → Пузырьковая диаграмма…", minitabMenu: "Graph → Bubble Plot", command: "BUBBLEPLOT",
              instructions: "Укажите C1 в поле «Ось Y», C2 в поле «Ось X» и C3 в поле «Размер пузырька». Каждая строка задаёт координаты и размер одного пузырька. Для сравнения групп добавьте столбец категорий в поле «Группировка».",
              example: "BUBBLEPLOT C1 * C2;\n  BSIZE C3."),
        .init(craft: WorkspaceAnalysisMethod.dotPlot.rawValue, minitab: "Dotplot",
              craftMenu: "Графики → Точечная диаграмма…", minitabMenu: "Graph → Dotplot", command: "DOTPLOT",
              instructions: """
              Выберите отклик. Значения попадают в интервалы по оси X. Точки в одном интервале складываются, показывая его частоту. При высокой частоте одна точка может представлять несколько наблюдений. Если сноска включена, под графиком появится подпись «До … наблюдений на точку».

              Для одного отклика можно выбрать до четырёх столбцов группировки, для нескольких — до трёх. Интервалы можно подобрать автоматически или задать число интервалов. Чтобы выделить связанные строки, используйте график, на котором каждой точке соответствует одно наблюдение и сохранена связь с листом. Последние настройки возвращаются через «Изменить последний диалог».
              """,
              example: "DOTPLOT C1 * C2."),
        .init(craft: "Рассеяние с распределениями", minitab: "Marginal Plot",
              craftMenu: "Графики → Рассеяние с распределениями…", minitabMenu: "Graph → Marginal Plot", command: "MARGPLOT",
              instructions: """
              Укажите X и Y и выберите гистограммы, диаграммы размаха или точечные диаграммы на обеих осях либо на одной. Каждая боковая диаграмма использует те же полные пары данных, что и точки в центре. В поле частот укажите числовой столбец, если строки представляют разное количество наблюдений.

              В форме доступны отбор строк и условие, подписи, шкалы, сетка, опорные линии и оформление символов. Для гистограмм можно включить подписи частот. В команде OPTION 1, 2 и 3 выбирают соответственно гистограмму, диаграмму размаха и точечную диаграмму; MARGIN 1 или 2 оставляет распределение только по X или Y.

              Чтобы добавить график в отчёт, откройте «Таблица или график», выберите результат и нажмите «График результата». Сохраните проект как .sigmatab: экспорт отчёта с таким отдельным графиком в MPX пока недоступен, а для открытия проекта нужна версия Craft с поддержкой этого элемента. Границы интервалов и внешний вид ещё сверяются с Minitab; открытие экспортированного графика MPX в Minitab не подтверждено.
              """,
              example: "MARGPLOT C2 * C1;\n  OPTION 1;\n  SYMBOL;\n  TYPE 2;\n  COLOR 25;\n  SIZE 1.5.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/marginal-plot/before-you-start/example/")),
        .init(craft: "Трёхмерная диаграмма рассеяния", minitab: "3D Scatterplot",
              craftMenu: "Графики → Трёхмерная диаграмма рассеяния…", minitabMenu: "Graph → 3D Scatterplot", command: "PLTX",
              instructions: """
              Выберите числовые X и Y и один или несколько откликов Z: для каждого Z строится отдельный график. До трёх столбцов задают группы; можно включить точки, линии проекции, выбрать плоскость и базу. Поворачивайте график мышью или меню «Поворот» и сохраняйте изображение кнопкой «Сохранить PNG».

              В разделе «Символы точек» задайте форму и цвет одной величиной для всех групп либо списком или числовым столбцом с одним значением на каждую отображённую группу. Размер задаётся одним числом. Неполные или избыточные списки групп Craft сейчас отклоняет; поведение Minitab ещё сверяется.

              Проект .sigmatab и экспорт MPX сохраняют данные для восстановления в Craft. Открытие созданного графика MPX в Minitab пока не подтверждено.
              """,
              example: "PLTX C3*C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74;\n  SIZE 1.5.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/3d-scatterplot/before-you-start/example/")),
        .init(craft: "Трёхмерная поверхность", minitab: "3D Surface Plot",
              craftMenu: "Графики → Трёхмерная поверхность…", minitabMenu: "Graph → 3D Surface Plot", command: "SURFACEPLOT",
              instructions: """
              Укажите числовые X, Y и Z, затем выберите поверхность или каркас. При необходимости добавьте измеренные точки и линии проекции. Для точек можно задать один код формы, один код цвета и размер; настройки доступны, когда включено отображение точек.

              Поверните график мышью или через меню «Поворот» и сохраните PNG. Для продолжения работы сохраните проект .sigmatab. Данные и параметры экспортируемого MPX восстанавливаются в Craft; открытие графика MPX в Minitab пока не подтверждено.
              """,
              example: "SURFACEPLOT C3*C2*C1;\n  SFIT;\n  SYMBOL;\n  TYPE 2;\n  COLOR 25.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/3d-surface-plot/before-you-start/example/")),
        .init(craft: "Символы точек", minitab: "Symbol attributes",
              craftMenu: "Графики → нужный график → Символы точек", minitabMenu: "Graph → нужный график", command: "SYMBOL",
              instructions: """
              Коды формы 1–10: круг, плюс, крест, звёздочка, точка, закрашенный круг, круг с точкой, круг с плюсом, круг с крестом, два круга.

              Коды 11–20: квадрат, закрашенный квадрат, квадрат с точкой, квадрат с крестом, ромб, закрашенный ромб, ромб с точкой, ромб с плюсом, треугольник вверх, закрашенный треугольник вверх.

              Коды 21–30: треугольник вверх с точкой, треугольник вправо, закрашенный треугольник вправо, треугольник вправо с точкой, треугольник влево, закрашенный треугольник влево, треугольник влево с точкой, треугольник вниз, закрашенный треугольник вниз, треугольник вниз с точкой.

              Для цвета Craft принимает коды 16–87 и 112–129; например, 16 — чёрный, 25 — красный, 74 — синий. Размер — положительный множитель от 0,01 до 100; поле можно оставить пустым. Это действующие границы Craft, а не подтверждённые ограничения Minitab.

              Для PLOT одно значение применяется ко всем точкам; список без групп назначается по порядку строк, а с группами — по порядку групп. Для 3D одно значение действует на все группы, а список должен содержать по одному значению на каждую отображённую группу. Параметры символов указываются непосредственно после SYMBOL, до REGRESS или PROJECT.
              """,
              example: "PLOT C2*C1;\n  SYMBOL C4;\n  TYPE 2 3;\n  COLOR 25 74.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf"),
              examplePageTitle: "Справочник команд Minitab"),
        .init(craft: StoredStatisticsDialog.displayTitle, minitab: "Display Descriptive Statistics",
              craftMenu: "Статистика → Основные статистики", minitabMenu: "Stat → Basic Statistics", command: "DESCRIBE",
              instructions: """
              Выберите числовой столбец с наблюдениями. Чтобы сравнить группы, укажите столбец группировки. Например, если C1 содержит время цикла, а C2 — смену, выполните DESCRIBE C1; BY C2.

              Сначала проверьте число наблюдений в каждой группе. Сравните средние или медианы, затем стандартные отклонения. Если нужен вид распределения, добавьте подкоманду GHISTOGRAM.
              """),
        .init(craft: WorkspaceAnalysisMethod.one.rawValue, minitab: "1-Sample t",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "ONET",
              instructions: """
              Сравните среднее одной выборки с заданным значением. Выберите числовой столбец или введите объём, среднее и стандартное отклонение в режиме «Сводные данные». Для получения только оценки и интервала снимите флажок «Проверять гипотезу». Для проверки укажите среднее при H₀, альтернативу и уровень доверия.

              В FamilyEnergyCost.MWX выберите Energy Cost (C2). Для двусторонней проверки против 200 на 25 наблюдениях среднее равно 330,56, а 95%-й доверительный интервал составляет от 266,92 до 394,20. При уровне значимости 0,05 значение p ≈ 0,000291 даёт основание отклонить H₀.
              """,
              example: """
              ONET C2;
                TEST 200;
                CONFIDENCE 95;
                ALTERNATIVE 0.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/1-sample-t/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.independent.rawValue, minitab: "2-Sample t",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "TWOT",
              instructions: """
              Сравните средние двух независимых выборок. Укажите два числовых столбца или один столбец значений и столбец групп. Для сводных данных введите объём, среднее и стандартное отклонение отдельно для каждой группы. Оставьте «Равные дисперсии» выключенным для метода Уэлча. Выберите разность при H₀, альтернативу и уровень доверия.

              В HospitalComparison.MWX выберите Rating (C1) и Hospital (C2), затем группы A и B в этом порядке. В каждой группе по 20 наблюдений. Среднее A выше среднего B на 21 балл. 95%-й интервал разности составляет от 14,23 до 27,77, значение p ≈ 0,000000395. Перестановка групп меняет знак разности.
              """,
              example: """
              TWOT C1 C2;
                TEST 0;
                CONFIDENCE 95;
                ALTERNATIVE 0.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/2-sample-t/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.paired.rawValue, minitab: "Paired t",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "PAIR",
              instructions: """
              Используйте парный тест, когда оба измерения в строке относятся к одному объекту. Craft вычитает второй столбец из первого и исключает строки, где отсутствует одно из измерений. Для сводных данных вводите число полных пар, среднее и стандартное отклонение разностей. Задайте разность при H₀, альтернативу и уровень доверия.

              В RestingHeartRate.MWX выберите Before (C1) и After (C2). На 20 полных парах средняя разность равна 2,20 уд/мин. 95%-й интервал составляет от 0,677 до 3,723 уд/мин, p ≈ 0,006989. Положительная разность означает, что исходная частота в среднем выше повторной.
              """,
              example: """
              PAIR C1 C2;
                TEST 0;
                CONFIDENCE 95;
                ALTERNATIVE 0.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/paired-t/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.oneProportion.rawValue, minitab: "1 Proportion",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "PONE",
              instructions: """
              Оцените долю выбранного события. Для исходных данных выберите столбец с двумя исходами и укажите, какой исход считать событием. Для сводных данных выберите «Число событий и испытаний». Доля при H₀ вводится от 0 до 1. Оставьте это поле пустым, чтобы получить только оценку и интервал.

              В примере Minitab введите 87 событий из 1000 испытаний и долю при H₀ 0,065. Выберите двустороннюю альтернативу, доверие 95% и скорректированный метод Блейкера. Оценка составляет 8,7%, доверительный интервал от 7,0617% до 10,6130%, p около 0,007. Интервал лежит выше 6,5%, а тест отклоняет H₀ при уровне значимости 0,05.
              """,
              example: """
              PONE 1000 87;
                TEST 0.065;
                CONFIDENCE 95;
                ALTERNATIVE 0;
                ABLAKER.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/1-proportion/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.twoProportions.rawValue, minitab: "2 Proportions",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "PTWO",
              instructions: """
              Сравните доли одного события в двух независимых выборках. Выберите два столбца, один столбец с группами или «Число событий и испытаний». Разность считается как доля первой выборки минус доля второй. Для раздельных оценок в Z-тесте оставьте «Общая оценка доли для Z» выключенной. При нулевой разности в H₀ Craft также показывает точный критерий Фишера.

              В примере Minitab введите 725 событий из 802 испытаний для первой выборки и 573 из 712 для второй. Проверка двусторонняя, разность при H₀ равна нулю, доверие 95%. Первая доля выше второй на 9,92 процентного пункта. Интервал от 6,37 до 13,48 процентного пункта целиком выше нуля. Перестановка выборок меняет знак разности.
              """,
              example: """
              PTWO 802 725 712 573;
                TEST 0;
                CONFIDENCE 95;
                ALTERNATIVE 0.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/2-proportions/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.oneVariance.rawValue, minitab: "1 Variance",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "ONEV",
              instructions: """
              Оцените разброс одной выборки. Выберите числовые столбцы для отдельной оценки по каждому или укажите объём и выборочную оценку разброса. Сначала выберите показатель. Для стандартного отклонения задайте значение при H₀ в единицах измерения, для дисперсии — в квадрате этих единиц. Пустое поле H₀ оставляет только оценку и интервал.

              Откройте BeamLength.MWX из примера Minitab. Для столбца Length выберите стандартное отклонение, H₀ = 1, двустороннюю альтернативу и доверие 95%. Для 50 наблюдений оценка равна 0,871, интервал Бонетта от 0,704 до 1,121, p = 0,275. При уровне значимости 0,05 оснований отклонить H₀ нет. Критерий χ² предполагает нормальное распределение. Метод Бонетта оценивает разброс по исходным наблюдениям.
              """,
              example: """
              ONEV 'Length';
                STDEV;
                STEST 1;
                CONFIDENCE 95;
                ALTERNATIVE 0.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/1-variance/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.twoVariances.rawValue, minitab: "2 Variances",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "TWOVARIANCES",
              instructions: """
              Сравните разброс двух независимых выборок. Укажите два числовых столбца, значения со столбцом групп или сводные данные по обеим выборкам. Выберите стандартное отклонение или дисперсию. Отчёт делит показатель первой группы на показатель второй. Значение 1 при H₀ соответствует равному разбросу. Для исходных данных доступны методы Бонетта и Левена. F-тест предполагает нормальность обеих выборок и используется для сводных данных.

              Откройте HospitalComparison.MWX из примера Minitab. Укажите Rating как значения, Hospital как группы. Выберите стандартное отклонение, отношение при H₀ = 1, двустороннюю альтернативу и доверие 95%. Для A относительно B отношение равно 0,658241. Интервалы Бонетта и Левена включают 1. Значения p равны 0,148 и 0,214, поэтому при уровне значимости 0,05 оснований отклонить H₀ нет.
              """,
              example: """
              TWOVARIANCES 'Rating' 'Hospital';
                STACKED;
                STDEV;
                STEST 1;
                CONFIDENCE 95;
                ALTERNATIVE 0.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/2-variances/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.normality.rawValue, minitab: "Normality Test",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "NORMTEST",
              instructions: """
              Выберите один числовой столбец и критерий. По умолчанию используется Андерсон — Дарлинг, который придаёт больший вес отклонениям в хвостах распределения. Для критериев Райана — Джойнера и Колмогорова — Смирнова используйте RJTEST и KSTEST. Для расчёта нужны хотя бы три наблюдения и ненулевой разброс.

              В разделе «Вероятностный график» выберите шкалу Y и при необходимости укажите опорные процентили. Для шкалы «Вероятность» вводите доли от 0 до 1, для остальных шкал — проценты от 0 до 100. Крайние значения не входят в диапазон. Подписи на оси X показывают значения, соответствующие выбранным процентилям.

              В FatContent.MWX выберите Percent Fat. Для 20 измерений критерий Андерсона — Дарлинга даёт AD ≈ 0,339 и p ≈ 0,463. При уровне значимости 0,05 оснований отклонить гипотезу нормальности нет. На графике проверьте, насколько близко точки лежат к прямой, особенно по краям.
              """,
              example: """
              NORMTEST 'Percent Fat';
                PERCENT;
                PTILES 25 50 75;
                DVALUE.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/normality-test/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.outlierTest.rawValue, minitab: "Outlier Test",
              craftMenu: "Анализ → Метод → Статистика", minitabMenu: "Stat → Basic Statistics", command: "OUTLIER",
              instructions: """
              Выберите числовые столбцы. Для проверки отдельно по группам укажите столбцы группировки. Выберите критерий Граббса или отношение Диксона, уровень значимости и проверяемый край ряда. Оба критерия предполагают нормальное распределение и проверяют один возможный выброс на выборку. Для сохранения индикаторов укажите по одному выходному столбцу на переменную. Единица отмечает исходную строку обнаруженного выброса.

              В HandleStrength.MWX выберите BreakStrength, критерий Граббса и «Наименьшее значение». Получите G ≈ 2,40 и p ≈ 0,044. При уровне значимости 0,05 значение 12,38 в строке 10 отмечается как выброс. Перед исправлением или исключением значения проверьте его происхождение.
              """,
              example: """
              OUTLIER 'BreakStrength';
                ALPHA 0.05;
                ALTERNATIVE -1;
                GOUTLIERPLOT.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/outlier-test/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.g.rawValue, minitab: "G Chart",
              craftMenu: "Анализ → Метод → Карты редких событий", minitabMenu: "Stat → Control Charts → Rare Event Charts", command: "GCHART",
              instructions: """
              Выберите даты событий или число возможностей. Если счётчик включает событие, выберите «Возможности до события включительно». Для дат проверьте, что число возможностей в день примерно постоянно. Историческую вероятность можно ввести в разделе «Границы и сигналы» или оценить по наблюдениям.

              В PostSurgicalInfections.MWX укажите «Даты событий» и столбец Date of infection. Вероятность составляет около 0,099 за день. Benneyan отмечает точки 30 и 31 в серии нулевых интервалов, когда несколько событий приходятся на один день.

              Выберите «Стадии по столбцу». Для отдельных переходов перечислите значения в поле «Начало стадии», текст и даты возьмите в кавычки. В разделе «Запись на лист» отметьте нужные результаты. В «Границы и сигналы» укажите дополнительные процентили или ограничители. Они меняют линии на карте, тесты выполняются по расчётным границам.

              В сессии HPROCESS задаёт столбец стадий, P — вероятность, LOCATION — выходной столбец оценки. STAGES сохраняет текстовые метки стадий, включая строки без точки. PPOINTS сохраняет точки, CENLINE — центр, TRESULTS — результаты тестов. Для CONLIMITS укажите по паре выходных столбцов на карту, сначала для нижней границы, затем для верхней.
              """,
              example: "GCHART 'Date of infection'.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/quality-and-process-improvement/control-charts/how-to/rare-event-charts/g-chart/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.t.rawValue, minitab: "T Chart",
              craftMenu: "Анализ → Метод → Карты редких событий", minitabMenu: "Stat → Control Charts → Rare Event Charts", command: "TCHART",
              instructions: """
              Выберите дату и время события, продолжительность или числовые интервалы. Для числовых интервалов укажите дни или часы. Выберите распределение Вейбулла или экспоненциальное. Пустые поля исторической формы и масштаба оставляют оценивание по данным.

              В NeedleSticks.MWX укажите «Дата и время событий» и столбец Date and time of needlestick. При настройках по умолчанию тест 2 отмечает точку 39. На этом участке последовательность интервалов выше центра соответствует меньшей частоте событий.

              Выберите «Стадии по столбцу». Для отдельных переходов перечислите значения в поле «Начало стадии», текст и даты возьмите в кавычки. В разделе «Запись на лист» отметьте нужные результаты. В «Границы и сигналы» укажите дополнительные процентили или ограничители. Они меняют линии на карте, тесты выполняются по расчётным границам.

              В сессии для часов укажите UNITS "Hours". WSHAPE 1 задаёт экспоненциальное распределение. HPROCESS задаёт стадии. PPOINTS сохраняет значения точек, TRESULTS — срабатывания выбранных тестов. Для CONLIMITS укажите по паре выходных столбцов на карту, сначала для нижней границы, затем для верхней.

              В разделе «Отображение» включите подписи границ и центра для всех стадий. Команда INLABELS помещает подписи внутри карты, OUTLABELS оставляет подписи последней стадии справа. Выберите «Показывать только последние наблюдения» или укажите DISPLAY 25 в сессии. «Разбиение карты» показывает сегменты по стадиям (SPLIT) или по заданному числу наблюдений (SPLIT 25). Границы, центральная линия и результаты тестов рассчитываются по всем наблюдениям. Снимите флажок «Показывать результаты тестов в отчёте» или используйте NSESSION, чтобы скрыть таблицу. Сигналы на карте и значения TRESULTS сохраняются.
              """,
              example: "TCHART 'Date and time of needlestick'.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/quality-and-process-improvement/control-charts/how-to/rare-event-charts/t-chart/before-you-start/example/")),
        .init(craft: "Гистограмма", minitab: "Histogram",
              craftMenu: "Графики → Гистограмма… или Графики → Конструктор графиков…", minitabMenu: "Graph → Histogram", command: "HISTOGRAM",
              instructions: """
              Добавьте гистограмму и назначьте числовой столбец. В примере время цикла записано в C1. Если нужно сравнить смены, задайте столбец группировки.

              По горизонтали отложены интервалы значений. Частота показывает число наблюдений в интервале. При сравнении групп смотрите на положение пиков, разброс и асимметрию. Сопоставляйте графики с одинаковыми границами интервалов.
              """, example: "HISTOGRAM C1."),
        .init(craft: WorkspaceAnalysisMethod.capability.rawValue, minitab: "Normal Capability Analysis",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Normal", command: "CAPA",
              instructions: """
              Выберите столбец измерений и задайте размер подгруппы или столбец её идентификаторов. Введите нижнюю и верхнюю границы допуска или одну из них. При необходимости задайте целевое значение. Проверьте стабильность процесса и применимость нормального распределения.

              Cpk оценивает пригодность по разбросу внутри подгрупп, Ppk учитывает общий разброс. Откройте PistonRingDiameter.MWX. При подгруппах по пять измерений и допусках 73,95–74,05 мм значения Cpk и Ppk равны примерно 1,619 и 1,596. Команда ниже запишет их в C2 и C3.
              """,
              example: """
              CAPA C1 5;
                LSPEC 73.95;
                USPEC 74.05;
                TARGET 74;
                CPK C2;
                PPK C3.
              """,
              examplePage: capabilityExample("normal-capability-analysis")),
        .init(craft: WorkspaceAnalysisMethod.normalSixpack.rawValue, minitab: "Normal Capability Sixpack",
              craftMenu: capabilityMenu, minitabMenu: minitabSixpackMenu + " → Normal", command: "SIXPACK",
              instructions: """
              Выберите измерения, подгруппы и допуски. На контрольных картах проверьте стабильность средних и разброса, а на вероятностном графике — применимость нормального распределения. Затем сопоставьте гистограмму и индексы пригодности с требованиями процесса.

              В PistonRingDiameter.MWX задайте подгруппы по 5 измерений, допуски 73,95–74,05 мм и цель 74 мм. На картах средних и размахов нет сигналов; p-значение проверки нормальности около 0,892, Cpk около 1,619. BREAKOUT 25 показывает все 25 подгрупп на графике последних измерений.
              """,
              example: """
              SIXPACK C1 5;
                LSPEC 73.95;
                USPEC 74.05;
                TARGET 74;
                BREAKOUT 25.
              """,
              examplePage: capabilityExample("normal-capability-sixpack", section: "capability-sixpack")),
        .init(craft: WorkspaceAnalysisMethod.betweenWithinCapability.rawValue, minitab: "Between/Within Capability Analysis",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Between/Within", command: "BWCAPA",
              instructions: """
              Используйте этот метод, если источники разброса действуют и внутри подгрупп, и между ними. Задайте столбец измерений, размер подгруппы или столбец идентификаторов, допуски и, при необходимости, целевое значение.

              В FilmThickness.MWX столбец C2 определяет рулоны. При допусках 47–53 мкм Cpk по совместному разбросу между и внутри рулонов составляет около 1,21, а Ppk по общему разбросу — около 1,15. Сопоставьте обе оценки с требованием к процессу.
              """,
              example: """
              BWCAPA C1 C2;
                LSPEC 47;
                USPEC 53;
                TARGET 50;
                CPK C3;
                PPK C4.
              """,
              examplePage: capabilityExample("between-within-capability-analysis")),
        .init(craft: WorkspaceAnalysisMethod.betweenWithinSixpack.rawValue, minitab: "Between/Within Capability Sixpack",
              craftMenu: capabilityMenu, minitabMenu: minitabSixpackMenu + " → Between/Within", command: "BWSIXPAC",
              instructions: """
              Задайте измерения, идентификаторы подгрупп или их размер, допуски и при необходимости цель. Карты индивидуальных значений и скользящих размахов показывают изменения средних между подгруппами. Отдельная карта проверяет разброс внутри подгрупп.

              В FilmThickness.MWX C2 содержит номера рулонов. При допусках 47–53 мкм и цели 50 мкм на трёх картах нет сигналов, а вероятностный график даёт p ≈ 0,286. Cpk по разбросу между и внутри рулонов около 1,206, Ppk по общему разбросу около 1,146. Сравните оба индекса с требованием к процессу.
              """,
              example: """
              BWSIXPAC C1 C2;
                LSPEC 47;
                USPEC 53;
                TARGET 50.
              """,
              examplePage: capabilityExample("between-within-capability-sixpack", section: "capability-sixpack")),
        .init(craft: WorkspaceAnalysisMethod.nonnormalCapability.rawValue, minitab: "Nonnormal Capability Analysis",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Nonnormal", command: "NNCAPA",
              instructions: """
              Выберите столбец измерений, распределение и хотя бы одну границу допуска. Убедитесь, что выбранное распределение описывает данные, особенно вблизи границы. Ppk отражает оценку общей пригодности со стороны худшего допуска.

              В TileWarping.MWX задайте распределение Вейбулла и верхний допуск 6 мм. Ppk составляет около 0,513, а наблюдаемая доля выше допуска — 70 000 на миллион. Сравнивайте наблюдаемую долю с расчётной оценкой по распределению в отдельных строках отчёта.
              """,
              example: """
              NNCAPA C1;
                WEIBULL;
                USPEC 6;
                PPK C2;
                PPMU C3.
              """,
              examplePage: capabilityExample("nonnormal-capability-analysis")),
        .init(craft: WorkspaceAnalysisMethod.nonnormalSixpack.rawValue, minitab: "Nonnormal Capability Sixpack",
              craftMenu: capabilityMenu, minitabMenu: minitabSixpackMenu + " → Nonnormal", command: "NNSIXPACK",
              instructions: """
              Выберите измерения, подгруппы, распределение и хотя бы один допуск. Сначала проверьте контрольные карты, затем вероятностный график выбранного распределения. Ppk оценивает общую пригодность процесса.

              В TileWarping.MWX задайте подгруппы по 10 плиток, распределение Вейбулла и верхний допуск 8 мм из шагов примера Minitab. На картах средних и стандартных отклонений нет сигналов; Ppk ≈ 0,766. Верхний допуск 6 мм из вводного абзаца того же примера даёт Ppk ≈ 0,513.
              """,
              example: """
              NNSIXPACK C1 10;
                WEIBULL;
                USPEC 8.
              """,
              examplePage: capabilityExample("nonnormal-capability-sixpack", section: "capability-sixpack")),
        .init(craft: WorkspaceAnalysisMethod.nonparametricCapability.rawValue, minitab: "Nonparametric Capability Analysis",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Nonparametric", command: "NPCAPA",
              instructions: """
              Укажите измерения и одну или обе границы допуска. Метод оценивает разброс по выборочным квантилям. При одном допуске Cnp не рассчитывается, а Cnpk соответствует этому допуску.

              На PulpBrightness.MWX при нижнем допуске 72 получите Cnpk около 0,887. Ниже допуска 2 наблюдения из 200, или 10 000 на миллион. Для вывода о пригодности учитывайте размер выборки и требуемый порог.
              """,
              example: """
              NPCAPA C1;
                LSPEC 72;
                CNPK C2;
                PPML C3.
              """,
              examplePage: capabilityExample("nonparametric-capability-analysis")),
        .init(craft: WorkspaceAnalysisMethod.distributionIdentification.rawValue, minitab: "Individual Distribution Identification",
              craftMenu: capabilityMenu, minitabMenu: "Stat → Quality Tools → Individual Distribution Identification", command: "DCAPA",
              instructions: """
              Задайте измерения, подгруппы и кандидатов для сравнения. Смотрите на вероятностные графики и тест Андерсона–Дарлинга. Малое p-значение указывает на несогласие модели с данными. Для распределений с дополнительным параметром результат теста отношения правдоподобий помогает решить, оправдано ли усложнение.

              В CalciumContent.MWX задайте размер подгруппы 1, сравните распределения и преобразования Бокса–Кокса и Джонсона. У нормальной модели AD ≈ 0,754 и p ≈ 0,046. После преобразований p ≈ 0,324 и p ≈ 0,986 соответственно. Для трёхпараметрического Вейбулла в отчёте указано p > 0,500. При выборе учитывайте форму данных и смысл модели для процесса.
              """,
              example: """
              DCAPA C1 1;
                ALL;
                BOXCOX;
                JOHNSON;
                RFITTESTS;
                RESTIMATE.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/quality-and-process-improvement/quality-tools/how-to/individual-distribution-identification/before-you-start/example/")),
        .init(craft: WorkspaceAnalysisMethod.automatedCapability.rawValue, minitab: "Automated Capability Analysis",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Automated", command: "ATCAPA",
              instructions: """
              Задайте столбец измерений, подгруппы и допуски. В режиме автоматического выбора Craft проверяет распределения по порядку и выбирает первое, которое проходит заданный порог. Если подходящего распределения нет, используется непараметрическая оценка. Смотрите таблицу подгонки и проверяйте, подходит ли выбранная модель процессу.

              В TileWarping.MWX при размере подгруппы 10 и верхнем допуске 6 мм выбран Вейбулл, Ppk составляет около 0,513. Команда сохранит название распределения в C2 и индекс в C3.
              """,
              example: """
              ATCAPA C1 10;
                AUTO;
                USPEC 6;
                DISTRIBUTION C2;
                PPK C3.
              """,
              examplePage: capabilityExample("automated-capability-analysis")),
        .init(craft: WorkspaceAnalysisMethod.multipleNormalCapability.rawValue, minitab: "Normal Capability Analysis for Multiple Variables",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Multiple Variables (Normal)", command: "MCAPA",
              instructions: """
              Выберите измерения и укажите размер подгруппы. Если один столбец содержит данные нескольких машин, задайте столбец машин как переменную группирования. Проверьте нормальность и стабильность отдельно для каждой группы.

              В PinLength.MWX сравните длину штифтов по машинам, пользуясь подгруппами по пять штук и допусками 13–25 мм. Ppk первой машины составляет около 0,909, второй — около 0,875. Индексы записываются в C3 по порядку групп в отчёте.
              """,
              example: """
              MCAPA "Length";
                BY "Machine";
                SIZE 5;
                LSPEC 13;
                USPEC 25;
                PPK C3.
              """,
              examplePage: capabilityExample("normal-capability-analysis-for-multiple-variables")),
        .init(craft: WorkspaceAnalysisMethod.multipleNonnormalCapability.rawValue, minitab: "Nonnormal Capability Analysis for Multiple Variables",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Multiple Variables (Nonnormal)", command: "MNCAPA",
              instructions: """
              Укажите измерения, переменную группирования при необходимости, распределение и допуски. Craft оценивает параметры распределения и Ppk отдельно для каждой группы. Проверяйте подгонку по каждой группе перед сравнением индексов.

              В PelletWeight.MWX укажите Weight, группировку по Machine, распределение Вейбулла и допуски 12–25 г. Ppk первой машины составляет около 0,91, второй — около 0,97. Вывод о соответствии требованиям зависит от допустимой доли выхода за допуски.
              """,
              example: """
              MNCAPA "Weight";
                BY "Machine";
                WEIBULL;
                LSPEC 12;
                USPEC 25;
                PPK C3.
              """,
              examplePage: capabilityExample("nonnormal-capability-analysis-for-multiple-variables")),
        .init(craft: WorkspaceAnalysisMethod.binomialCapability.rawValue, minitab: "Binomial Capability Analysis",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Binomial", command: "BCAPA",
              instructions: """
              Укажите число дефектных единиц и объём каждой проверенной партии. Для одинаковых партий можно задать постоянный объём. На P-карте проверьте стабильность доли дефектных единиц до интерпретации общей оценки.

              В UnansweredCalls.MWX C2 содержит число пропущенных звонков, C1 — число всех звонков. Доля пропущенных составляет около 9,57%, или 95 657 на миллион. Команда запишет оценку на миллион в C3.
              """,
              example: """
              BCAPA C2 C1;
                PPM C3.
              """,
              examplePage: capabilityExample("binomial-capability-analysis")),
        .init(craft: WorkspaceAnalysisMethod.poissonCapability.rawValue, minitab: "Poisson Capability Analysis",
              craftMenu: capabilityMenu, minitabMenu: minitabCapabilityMenu + " → Poisson", command: "PCAPA",
              instructions: """
              Укажите число дефектов и объём проверки, например длину провода в метрах. В одной единице может быть несколько дефектов. U-карта показывает изменение числа дефектов на единицу с учётом объёма проверки.

              В WireDefects.MWX C1 содержит число слабых мест, C2 — длину. Получите около 0,02652 дефекта на метр, или примерно один дефект на 37,7 м. На U-карте есть точка за контрольным пределом, которую следует исследовать перед выводом о стабильности.
              """,
              example: """
              PCAPA C1 C2;
                DPU C3.
              """,
              examplePage: capabilityExample("poisson-capability-analysis")),
        .init(craft: "Полностью вложенная ANOVA", minitab: "Fully Nested ANOVA",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Stat → ANOVA → Fully Nested ANOVA", command: "NESTED",
              instructions: "Слева от знака равенства перечислите до 50 числовых откликов, справа — до 9 случайных факторов от внешнего к внутреннему. Например, в C1 и C2 находятся измерения, в C3 — номер цеха, в C4 — номер партии внутри цеха. Для каждого отклика создаётся отдельный результат. В несбалансированном плане значения F и p не выводятся.",
              example: "NESTED C1-C2 = C3 C4."),
        .init(craft: "Контрольные границы и центральная линия", minitab: "Control limits and center line",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "View → Command Line/History", command: "CLIMITS / CLINE",
              instructions: """
              Введите в C1 числа 2, 4, 8, 6 и 10 по одному в строке. Выполните пример целиком. На карте C появятся две синие границы и зелёная пунктирная линия с подписью среднего значения 6.

              Внутри команды карты укажите CLIMITS для обеих границ или CLINE для центральной линии. Следом задайте цвет (COLOR), толщину (SIZE) и вид линии (TYPE). LSHOW 0 скрывает числовые подписи выбранных линий, а LSHOW 1 показывает их. В примере скрыты только подписи границ.

              Эти подкоманды меняют оформление. Чтобы изменить расстояние от центра до границ, используйте DEFTEST с правилом 1.
              """, example: """
              CCHART C1;
                CLIMITS;
                COLOR 4;
                SIZE 2;
                LSHOW 0;
                CLINE;
                COLOR 3;
                TYPE 2;
                LSHOW 1.
              """),
        .init(craft: "Чувствительность правил контрольных карт", minitab: "Define sensitivity of tests for special causes",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "View → Command Line/History", command: "DEFTEST",
              instructions: """
              После DEFTEST укажите номер правила и его параметр. Для правила 1 это расстояние от центральной линии до контрольной границы в стандартных отклонениях (от 1 до 6). Отдельная команда меняет настройку следующих карт в сеансе. Подкоманда внутри карты действует только на эту карту. Чтобы выбрать проверяемые правила, используйте TEST.

              На картах R, S, MR и C команда TEST принимает только правила 1–4. В DEFTEST можно задать и параметры правил 5–8. Например, DEFTEST 5 3 проходит проверку, но не меняет результат на этих картах.

              Введите в C1 числа 2, 4, 8, 6 и 10 по одному в строке. Пример задаёт для сеанса ширину 3σ. На первой карте границы сужены до 1σ, поэтому отмечены строки 1 и 5. На второй карте снова действует 3σ, сигналов нет.
              """, example: "DEFTEST 1 3.\nCCHART C1;\n  TEST 1;\n  DEFTEST 1 1.\nCCHART C1;\n  TEST 1."),
        .init(craft: "Симплексный график для трёх факторов процесса", minitab: "Simplex Design Plot",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Stat → DOE → Mixture → Simplex Design Plot", command: "%SIMPROC",
              instructions: """
              Откройте новый пустой лист. Первая команда примера запишет данные в C1–C6. В C1–C3 заданы доли компонентов смеси. Их сумма в каждой строке равна 1. В C4–C6 указаны три фактора процесса с двумя уровнями каждый. Столбцы должны быть одинаковой длины.

              На восьми панелях показаны все сочетания уровней. Сравните положение точек при разных настройках процесса. SINGLE задаёт порядок осей, PROCESS выбирает факторы. Для ограничения области смеси добавьте LN1, например «LN1 0 1 0 0 0.6» ограничит долю первого компонента значением 0,6. %SIMPROC встроена в Craft и не требует файла макроса.
              """, example: """
              READ C1-C6
              1 0 0 0 0 0
              0 1 0 0 0 1
              0 0 1 0 1 0
              0.5 0.5 0 0 1 1
              0.5 0 0.5 1 0 0
              0 0.5 0.5 1 0 1
              0.2 0.3 0.5 1 1 0
              0.4 0.4 0.2 1 1 1
              END
              %SIMPROC C1-C3;
                SINGLE C1 C2 C3;
                PROCESS C4-C6;
                TOTAL 1.
              """),
        .init(craft: "Диагностика карты P", minitab: "P Chart Diagnostic",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Stat → Control Charts → Attributes Charts → P Chart Diagnostic", command: "PDIAGNOSTIC",
              instructions: "В C1 укажите число дефектных изделий, в C2 — число проверенных изделий в каждой выборке. При постоянном объёме вместо C2 можно ввести целое число. Число дефектных изделий не может превышать объём выборки. Для расчёта по выборкам с 1-й по 12-ю добавьте подкоманду ESTIMATE 1:12. Чтобы исключить вторую выборку, используйте вместо неё OMIT 2. Сравните наблюдаемый и ожидаемый разброс при выборе между картой P и картой Лейни P′.",
              example: "PDIAGNOSTIC C1 C2."),
        .init(craft: "Диагностика карты U", minitab: "U Chart Diagnostic",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Stat → Control Charts → Attributes Charts → U Chart Diagnostic", command: "UDIAGNOSTIC",
              instructions: "В C1 укажите число дефектов, в C2 — объём каждой выборки. На одной единице возможно несколько дефектов. Вместо C2 можно указать постоянный положительный объём. Подкоманда OMIT исключает указанные выборки, а ESTIMATE оставляет только указанные. Выберите одну из них. Сравните наблюдаемый и ожидаемый разброс при выборе между картой U и картой Лейни U′.",
              example: "UDIAGNOSTIC C1 C2."),
        .init(craft: "Преобразовать столбцы в дату и время", minitab: "Change data type to date/time",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "DATE",
              instructions: "Укажите исходные столбцы, затем столько же столбцов назначения. Выберите свободные столбцы, чтобы сохранить прежние данные. Пример заменяет содержимое C3 и C4 датами из C1 и C2. Допустимы текстовые даты и числовые значения в сутках. Дробная часть суток задаёт время. Пропуски сохраняются. Если дату распознать нельзя, команда целиком отменяется. Подкоманда FORMAT пока недоступна.",
              example: "DATE C1-C2 C3-C4."),
        .init(craft: "Задать формат даты и времени", minitab: "Change the format of date/time columns",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "FDATE/TIME",
              instructions: "Укажите столбцы дат или номера пустых столбцов. В примере 25 мая 2018 года отображается как 5-25-18. Цифра 2 перед DT задаёт число столбцов. Для одного столбца используйте FORMAT (DTm/d/yy). Для даты используйте один разделитель во всей маске (косую черту, дефис, точку или пробел). Для времени доступны hh:mm и hh:mm:ss. Маска mmmm yyyy показывает «Январь 2018» при русской локали и «January 2018» при английской. Для даты со временем выберите yyyy-mm-dd hh:mm:ss или m/d h:mm. Если скрыть время, оно сохранится в исходных данных.",
              example: "FDATE/TIME C1-C2;\nFORMAT (2DTm-d-yy)."),
        .init(craft: "Задать числовой формат столбцов", minitab: "Change columns to numeric format",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "FNUMERIC",
              instructions: "Укажите номер нового столбца или выберите существующий числовой столбец. Пример задаёт два знака после запятой в C4. Формат меняет отображение и сохраняет исходную точность чисел. Для автоматического выбора формата замените FIXED 2 на AUTO.",
              example: "FNUMERIC C4;\nFIXED 2."),
        .init(craft: "Задать текстовый формат столбцов", minitab: "Change the format of text columns",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "FTEXT",
              instructions: "Перед вводом кодов с ведущими нулями укажите пустые столбцы без формул и условного форматирования. Если столбца ещё нет, укажите его номер, например C2. По имени можно выбрать только существующий столбец. После команды введите 00123. В ячейке сохранятся все пять знаков. Текстовые столбцы останутся без изменений. Если в диапазоне есть числа или даты, команда отменится целиком.",
              example: "FTEXT C1-C2."),
        .init(craft: "Показать данные", minitab: "Display Data",
              craftMenu: "Данные → Показать данные…", minitabMenu: "Command Line", command: "PRINT",
              instructions: "Чтобы вывести значения в результатах, укажите номера столбцов, матриц или констант. Пример выводит константы от K1 до K5 в одной таблице. Слева указаны номера и имена, справа — значения. Сначала задайте их значения. Для просмотра первых трёх столбцов введите PRINT C1-C3.",
              example: "PRINT K1-K5."),
        .init(craft: "Рассчитать шкалу графика", minitab: "Determine appropriate scaling for a graph",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "GSCALE",
              instructions: "Задайте минимум и максимум данных числами или константами. Чтобы ограничить число отметок, укажите NMINIMUM и NMAXIMUM в пределах от 2 до 100. Сохраните нужные результаты в разных константах K. NTICKS возвращает число отметок, TMINIMUM и TMAXIMUM — крайние отметки, TINCREMENT — шаг, SMINIMUM и SMAXIMUM — границы оси. Границы оси могут выходить за крайние отметки. Пример сохраняет все шесть значений в K1–K6.",
              example: """
              GSCALE -13 37;
                NMINIMUM 4;
                NMAXIMUM 6;
                NTICKS K1;
                TMINIMUM K2;
                TMAXIMUM K3;
                TINCREMENT K4;
                SMINIMUM K5;
                SMAXIMUM K6.
              """),
        .init(craft: "Определить тип данных", minitab: "Determine the data type of a column or a constant",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "DTYPE",
              instructions: "Укажите столбец или константу, затем свободную константу для результата. Код 0 означает текст, 1 — число с дробной частью, 2 — целые числа, 3 — столбец дат и времени, 10 — отсутствие данных. Для кода 1 достаточно одного дробного значения. Даты в константах хранятся как числа. Используйте DTYPE отдельной командой.",
              example: "DTYPE C1 K1."),
        .init(craft: "Примечание к результатам", minitab: "NOTE",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "NOTE",
              instructions: "Чтобы подписать этап расчёта, введите NOTE и текст на отдельной строке. В результатах появится «Примечание», а в истории сохранится вся команда. Знак # и кавычки входят в текст. Точка с запятой допустима внутри строки. В конце строки она остановит выполнение с ошибкой.",
              example: "NOTE Этап 1; проверка #2."),
        .init(craft: "Выполнить сценарий Exec", minitab: "Run an Exec", craftMenu: "Файл → Выполнить сценарий Exec…", minitabMenu: "File → Run an Exec", command: "EXECUTE",
              instructions: "Выберите сценарий .MTB и задайте число повторов. Команды сессии выполняются на активном листе. Макросы Minitab (.MAC), в том числе MACRO и GMACRO, пока не поддерживаются. Вызовы %CONTPROC и %FORM остановят сценарий с сообщением об ограничении. Переименование .MAC в .MTB не преобразует макрос в сценарий. Для симплексного графика используйте встроенную команду %SIMPROC.\n\nВ бета-версии для macOS нельзя запустить сценарий Python (PYSC) или R (RSCR), передать результаты в PowerPoint (XPPOINT) или Word (XWORD). Это ограничение действует и в панели команд. Exec остановится на такой команде. Проверьте результаты предыдущих шагов, прежде чем повторять сценарий."),
        .init(craft: "Показывать команды Exec", minitab: "ECHO", craftMenu: "Панель команд", minitabMenu: "Command Line", command: "ECHO",
              instructions: "Введите ECHO. перед запуском файла .MTB или внутри него, чтобы видеть команды в результатах. Режим действует и во вложенных сценариях до NOECHO. По умолчанию вывод выключен. Строки данных READ, SET и TSET и команды ODBC не выводятся. Для каждого запуска файла команды собраны в одном отчёте с именем файла. В него попадают и комментарии после #. Не указывайте в них пароли. В режиме ECHO примечание NOTE видно в отчёте один раз. Команда NOECHO завершает вывод, и следующая NOTE создаёт отдельное примечание."),
        .init(craft: "Скрыть команды Exec", minitab: "NOECHO", craftMenu: "Панель команд", minitabMenu: "Command Line", command: "NOECHO",
              instructions: "Введите ECHO. перед запуском файла .MTB или внутри него, чтобы видеть команды в результатах. Режим действует и во вложенных сценариях до NOECHO. По умолчанию вывод выключен. Строки данных READ, SET и TSET и команды ODBC не выводятся. Для каждого запуска файла команды собраны в одном отчёте с именем файла. В него попадают и комментарии после #. Не указывайте в них пароли. В режиме ECHO примечание NOTE видно в отчёте один раз. Команда NOECHO завершает вывод, и следующая NOTE создаёт отдельное примечание."),
        .init(craft: "Прочитать данные в столбцы", minitab: "Read data into columns",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Command Line", command: "READ",
              instructions: """
              Начните с пустого листа. В примере каждая строка содержит два измерения. После END проверьте значения в C1 и C2. Звёздочка обозначает пропуск.

              Чтобы прочитать файл, вместо строк данных и END поставьте после списка столбцов точку с запятой и на следующей строке введите FILE "Измерения.DAT". Для полей фиксированной ширины добавьте FORMAT с тем же описанием полей, что и в WRITE. Если первая строка содержит заголовки, пропустите её подкомандой SKIP 1. Завершайте каждую промежуточную строку точкой с запятой, последнюю — точкой.

              READ распознаёт UTF-8 и UTF-16 по метке кодировки. Если метки нет, команда сначала пробует UTF-8. Если прочитать файл не удалось, она пробует Windows-1251. Настройки импорта текста на READ не влияют.
              """,
              example: """
              READ C1 C2
              10 12
              15 *
              20 24
              END.
              """),
        .init(craft: "Вывести данные на экран или в файл", minitab: "Write data to the screen or a data file",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Command Line", command: "WRITE",
              instructions: """
              Пример выводит две строки по два целых числа. В FORMAT (2I5) каждое число занимает пять позиций. Для дробных чисел используйте F7.2, для научной записи — E11.6. Формат G7 подбирает точность по ширине и сообщает об ошибке, если число нельзя сохранить точно.

              Для записи в файл добавьте после WRITE C1 C2; отдельные строки FILE "Измерения.DAT"; и NOREPLACE. Эта подкоманда защитит существующий файл от замены. Без неё Craft перезапишет файл. Выбирайте столбцы одинаковой длины. Допустимы DAT и TXT в рабочем каталоге.

              Вместо FORMAT используйте TAB для разделения табуляцией. Добавьте NONAMES, чтобы убрать заголовки. По умолчанию файл записывается в UTF-8. UTEXT выбирает UTF-16, TEXT — Windows-1251. Перед чтением нового файла через READ дождитесь завершения записи и запустите READ отдельно.
              """,
              example: """
              READ C1 C2
              1 12
              -123 9
              END.
              WRITE C1 C2;
                FORMAT (2I5).
              """),
        .init(craft: "Записать результаты сеанса", minitab: "Save session output",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Command Line", command: "OUTFILE",
              instructions: """
              Пример добавляет строку с тремя числами в файл «Измерения.LIS» в рабочем каталоге. Проверьте каталог командой CD. Перед запуском выберите другое имя, если такой файл уже используется.

              Craft записывает текст и таблицы без изображений. Допустимы LIS и TXT в UTF-8. Новые результаты добавляются в конец файла. Для замены содержимого завершите строку OUTFILE точкой с запятой и добавьте REPLACE. на следующей строке. Запись продолжается между запусками команд до NOOUTFILE или смены проекта.
              """,
              example: """
              OUTFILE "Измерения".
              WRITE 10 20 30.
              NOOUTFILE.
              """),
        .init(craft: "Остановить запись результатов", minitab: "NOOUTFILE",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Command Line", command: "NOOUTFILE",
              instructions: "Введите NOOUTFILE. После этого новые результаты останутся в проекте и не попадут в файл. Ранее записанные строки сохранятся. Чтобы продолжить запись, снова укажите имя файла в OUTFILE.",
              example: "NOOUTFILE."),
        .init(craft: "Изменить подробность вывода", minitab: "Control the amount of output",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Command Line", command: "BRIEF",
              instructions: """
              В примере BRIEF 0 скрывает сводку плана Бокса — Бенкена. Подкоманда DESIGN всё равно записывает 15 опытов на лист. WRITE выводит стандартные номера опытов из C1. Последняя команда возвращает уровень 2.

              В планах BBDESIGN и CCDESIGN уровни 1 и 2 показывают сводку, уровень 3 добавляет матрицу плана. Чтобы изменить вывод только для одного расчёта, задайте BRIEF как подкоманду. Уровни зависят от метода. Например, ARIMA при нуле не записывает статистики. Для части команд общий уровень пока не применяется.
              """,
              example: """
              BRIEF 0.
              BBDESIGN 3;
                DESIGN.
              WRITE C1.
              BRIEF 2.
              """),
        .init(craft: "Текущий рабочий каталог", minitab: "Current directory",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "CD",
              instructions: "Введите CD, чтобы показать текущий каталог. Укажите путь, чтобы сменить его до закрытия проекта. EXECUTE, READ и WSAVE используют этот каталог для относительных путей. WRITE и OUTFILE создают в нём файлы, если указано имя без пути. Путь с пробелами заключите в кавычки.",
              example: #"CD "Результаты"."#),
        .init(craft: "Выбрать активный лист", minitab: "Make a worksheet active",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "WORKSHEET",
              instructions: """
              Укажите имя существующего листа в кавычках или текстовую константу текущего листа. Регистр букв не важен. Если имя не найдено или совпадает у нескольких листов, выполнение остановится.

              Чтобы переименовать лист, введите две строки
              WORKSHEET "Лист 1";
                RENAME "Измерения".

              Вместо нового имени в кавычках можно указать текстовую константу. Выберите имя, которое свободно в проекте. После переименования лист станет активным.

              Каждую подкоманду вводите с новой строки. Из нескольких подкоманд CURRENT и RENAME действует последняя. В примере ниже CURRENT выберет лист без переименования. CLOSE и NOPROMPT пока недоступны.
              """,
              example: """
              WORKSHEET "Лист 1";
                RENAME "Измерения";
                CURRENT.
              """),
        .init(craft: "Сохранить лист из командной строки", minitab: "Save Worksheet",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "File → Save Worksheet As", command: "WSAVE",
              instructions: "Введите имя файла в кавычках. По умолчанию сохраняется MWX. Для другого формата добавьте FTYPE и название формата на отдельных строках. XLSX сохраняет все листы в порядке книги и записывает значения формул. CSV и TEXT без префикса U используют Windows-1251 без метки кодировки. Символы вне этой кодировки заменяются знаком вопроса. Чтобы сохранить весь текст, выберите U8CSV или U8TEXT. U8CSV и U8TEXT пишут UTF-8 с меткой кодировки. UCSV и UTEXT пишут UTF-16 с меткой кодировки. Даты записываются в формате листа. Чтобы при повторном открытии распознать даты вида 15.03.2023, в разделе «Файл → Параметры → Импорт текста» включите «Даты и кавычки Minitab (WSAVE)». При открытии через меню «Файл» для CSV и TEXT в Windows-1251 включите «Windows-1251 для файлов без метки кодировки». Снимите этот флажок перед открытием UTF-8 без метки. Для UTF-8 и UTF-16 с меткой менять настройку не нужно. Если важны номера строк, снимите флажок «Пропускать пустые строки». Числовой пропуск обозначается звёздочкой, текстовый остаётся пустым. В CSV поля по умолчанию разделены запятыми, в TXT — табуляцией. FIELD меняет разделитель полей, TDELIMITER задаёт кавычки, DECSP меняет десятичный знак. NOVNAMES убирает заголовки в XLSX и текстовых файлах. Для замены пропусков в текстовом файле добавьте MISSING, затем NUMERIC '*' -99 для чисел или TEXT ' ' 'NA' для текста. Укажите исходные маркеры '*' и пробел в кавычках. Замена текста действует на ячейку с одним пробелом. Пустая ячейка остаётся пустой. Другие исходные маркеры и константы пока не поддерживаются. Относительный путь отсчитывается от рабочего каталога команд. Существующий файл с тем же именем заменяется. При повторном чтении текстовой выгрузки включите «Даты и кавычки Minitab (WSAVE)» в параметрах импорта текста. Это сохранит текстовые коды в кавычках, например «*» и «-99».",
              example: #"WSAVE "План Тагути.MWX"."#),
        .init(craft: WorksheetExternalCommandView.title, minitab: "Execute External Command",
              craftMenu: "Правка → Связи листа → Выполнить внешнюю команду…", minitabMenu: "Edit → Worksheet Links → Execute External Command", command: "AppleScript",
              instructions: "Вместо XDEXEC используйте этот диалог. Команды Windows DDE в нём не выполняются. Выберите приложение, поддерживающее AppleScript. Введите одну команду из словаря приложения и нажмите «Выполнить». Запускайте только понятные вам команды. Перед подтверждением доступа в macOS проверьте приложение. Максимальная длина команды — 4096 байт в UTF-8, ответа — 64 КБ вместе со служебным переводом строки. Ответ или ошибка появятся в диалоге. Скопируйте нужный ответ до изменения команды. Например, выберите Microsoft Excel и запросите его версию.",
              example: "get version"),
        .init(craft: WorkspaceAnalysisMethod.twoLevelFactorial.rawValue, minitab: "Create Factorial Design",
              craftMenu: designMenu, minitabMenu: minitabFactorialMenu, command: "FFDESIGN",
              instructions: """
              Задайте число факторов и выберите число опытов полного или дробного плана. Укажите нижний и верхний уровни, повторы, блоки и центральные точки. Включите рандомизацию, если будете выполнять опыты в случайном порядке. StdOrder показывает порядок построения матрицы, RunOrder — порядок выполнения опытов.
              В примере шесть факторов и 16 опытов вместо 64. План разрешения IV разделяет главные эффекты и парные взаимодействия, но некоторые парные взаимодействия смешаны между собой. Перед опытом проверьте таблицу смешения и добавьте столбец для измеренного отклика.
              """,
              example: """
              FFDESIGN 6 16;
                DESIGN;
                BRIEF 3.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistical-modeling/doe/how-to/factorial/create-factorial-design/create-2-level-factorial-default-generators/before-you-start/example-of-a-2-level-fractional-design/")),
        .init(craft: "Анализ плана с трудноизменяемым фактором", minitab: "Analyze Split-Plot Design",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: minitabFactorialMenu, command: "SPFACTORIAL",
              instructions: """
              Подготовьте сбалансированный план 2 × 2. В C1 запишите числовой отклик, в C2 — номер целого участка, в C3 — давление, в C4 — скорость. На каждом уровне давления нужны хотя бы два независимых участка. Внутри каждого участка сохраняйте давление постоянным и испытайте оба уровня скорости с одинаковым числом повторов. Не оставляйте пропусков.

              Для проверки давления используйте ошибку целых участков. Для скорости и взаимодействия давления со скоростью используется ошибка подучастков. Сравните p каждого эффекта с выбранным уровнем значимости. В этом варианте доступны два фактора и их взаимодействие без блоков и ковариат.
              """,
              example: """
              SPFACTORIAL;
                RESPONSE C1;
                FACTOR C3 C4;
                HTCHANGE C3;
                WPID C2;
                TERMS C3 C4 C3*C4.
              """),
        .init(craft: WorkspaceAnalysisMethod.factorialAnalysis.rawValue, minitab: "Analyze Factorial Design",
              craftMenu: designMenu, minitabMenu: minitabFactorialMenu, command: "FFACTORIAL",
              instructions: """
              Укажите числовой отклик и члены модели. Для распознанного плана Craft подставит факторы и служебные столбцы. При необходимости добавьте ковариаты, блоки и центральные точки. Для двухуровневого плана проверьте эффекты по таблице ANOVA и диаграмме Парето, затем посмотрите остатки.
              В InsulationProperties.MWX отклик Strength анализируется по четырём факторам, их парным взаимодействиям и ковариате MeasTemp. Пример даёт R² около 98,02%. Для каждого из четырёх главных эффектов p меньше 0,05.
              """,
              example: """
              FFACTORIAL;
                RESPONSE C12;
                FACTOR C5-C8;
                COVARIATES C9;
                TERMS C9 C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8;
                GPARETO;
                GFOURPACK C2.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistical-modeling/doe/how-to/factorial/analyze-factorial-design/before-you-start/example/")),
        .init(craft: "Прогноз по факторному плану", minitab: "Predict (Factorial Design)",
              craftMenu: "Отчёт факторного плана → Прогноз по сохранённой модели",
              minitabMenu: minitabFactorialMenu, command: "PREDICT",
              instructions: """
              Постройте модель для нужного отклика и откройте прогноз из её отчёта. Введите значения факторов в исходных единицах и выберите нужные уровни текстовых факторов. Команда использует среднее обучающих наблюдений для ковариаты, если KCOVARIATES не задана. Для нескольких наблюдений можно указать столбцы новых значений.
              После примера анализа InsulationProperties.MWX подставьте материал Formula1, давление 75, температуру впрыска 85 и охлаждения 25. Прогноз Strength ≈ 23,247. При 95% доверительный интервал оценивает средний отклик, а предиктивный — отдельное новое наблюдение.
              """,
              example: """
              PREDICT C12;
                KPREDICTORS 'Formula1' 75 85 25.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/datasets/doe-data-sets/insulation-properties-data/")),
        .init(craft: WorkspaceAnalysisMethod.factorialPlots.rawValue, minitab: "Factorial Plots",
              craftMenu: designMenu, minitabMenu: minitabFactorialMenu, command: "FACPLOT",
              instructions: """
              Выберите отклик, переменные и тип графиков. Средние по модели рассчитываются по сохранённой модели. Средние по данным описывают наблюдаемые значения. На графике главного эффекта смотрите, как среднее меняется между уровнями фактора. Непараллельные линии на графике взаимодействия указывают, что эффект зависит от уровня второго фактора. Значимость проверяйте по ANOVA.
              В InsulationProperties_model.MWX выберите сохранённую модель Insulation и факторы Material, InjTemp и CoolTemp. Сравните линии для Formula1 и Formula2 на графике Material × CoolTemp.
              """,
              example: """
              FACPLOT 'Insulation';
                FACTORS C5 C7 C8;
                GMAIN;
                GINT;
                LOWER;
                GMODEL.
              """,
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/statistical-modeling/using-fitted-models/how-to/factorial-plots/before-you-start/example-with-a-factorial-design/")),
        .init(craft: TaguchiDesign.title, minitab: "Create Taguchi Design",
              craftMenu: "Статистика → Планирование экспериментов → Тагути",
              minitabMenu: "Stat → DOE → Taguchi", command: "OADESIGN",
              instructions: """
              Для стандартного плана выберите «Заполнить факторы по массиву». Форма установит число факторов и числовые уровни из выбранного массива. Ручные назначения столбцов сбрасываются. Если вы задаёте план вручную, укажите число факторов и введите уровни каждого через пробел, затем выберите массив с нужным числом опытов.

              Чтобы назначить факторы столбцам массива, укажите номер для каждого фактора. Для расчёта взаимодействий оставьте номера пустыми и введите пары факторов, например A B. В динамическом плане дополнительно задайте числовые уровни сигнального фактора.

              Число после OADESIGN задаёт количество опытов. Дальше идут пары чисел — число уровней и число факторов с такими уровнями. Например, в L18 один двухуровневый фактор и семь трёхуровневых. В L54 один двухуровневый фактор и 25 трёхуровневых. Для каждого плана выполните только один блок в окне «Вид → Команды сессии».

              L18
              OADESIGN 18 2 1 3 7;
                DESIGN;
                COLUMNS 1 2 3 4 5 6 7 8.

              L54
              OADESIGN 54 2 1 3 25;
                DESIGN;
                COLUMNS 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26.

              В примере L16 задаются 16 опытов, четыре фактора по четыре уровня и три по два. COLUMNS задаёт номера столбцов массива, а DESIGN сохраняет план на листе. Проверьте назначения в таблице «Распределение факторов». Каждая строка «Матрицы плана» задаёт комбинацию уровней для одного опыта. После проведения опытов внесите измеренный отклик в отдельный столбец листа.
              """,
              example: """
              OADESIGN 16 4 4 2 3;
                DESIGN;
                COLUMNS 1 2 3 4 5 6 7.
              """),
        .init(craft: TaguchiAnalysis.title, minitab: "Analyze Taguchi Design",
              craftMenu: "Статистика → Планирование экспериментов → Тагути",
              minitabMenu: "Stat → DOE → Taguchi", command: "ROBUST",
              instructions: """
              Откройте лист с проведённым экспериментом. Если он содержит только данные, отметьте столбцы факторов через «Определить собственный план Тагути». В анализе выберите управляемые факторы и числовые столбцы с измерениями при разных условиях шума. Для статического плана задайте цель отношения сигнал/шум. Для динамического выберите сигнальный фактор и способ задания опорной точки.

              В динамическом плане включите «Отклик от сигнала с линией подгонки» или добавьте GSCATTER к команде с DYNAMIC. Каждая панель показывает все измерения для одной комбинации факторов и её подогнанную линию. Панели с большим отношением сигнал/шум показаны первыми. Сравните разброс точек вокруг линии в первых и последних панелях.

              В разделе «Таблицы откликов» отметьте отношение сигнал/шум, средние или наклоны и стандартные отклонения. Если снять все флажки, анализ по-прежнему рассчитает характеристики опытов и выбранные модели и графики. TSN, TMEANS, TSLOPES и TSTDS выводят соответствующие таблицы.

              Включите «Линейные модели и ANOVA» и раскройте «Показатели для моделей». Оставьте хотя бы один показатель. Например, для GolfBall выберите отношение сигнал/шум и средние, чтобы сохранить диагностику только этих двух моделей. Для динамического плана вместо средних доступны наклоны. В разделе «Показатели для графиков» можно выбрать другой набор после включения графиков главных эффектов.

              На листе GolfBall факторы находятся в C1–C4, расстояния полёта при двух условиях — в C5 и C6. HIGHER задаёт цель «Больше — лучше». В таблице откликов ищите уровни с высоким отношением сигнал/шум. Ранг показывает, у каких факторов разница между уровнями больше. Сравните также средний отклик. DOE сохраняет модели для прогноза из меню. SNRATIO и MEANS записывают рассчитанные характеристики в C10 и C11 для команды OAPREDICT.

              Если в модель входят только C1 и C2, оставьте флажок «Различать опыты по всем факторам плана». Тогда Craft добавит DESIGN C1 C2 C3 C4 и сохранит восемь опытов GolfBall для графика остатков. Без флажка программа объединит опыты в четыре группы по C1 и C2.

              Чтобы сравнить взаимодействия, перечислите нужные пары факторов, например C1*C2, и включите «Графики главных эффектов». В матрице фактор строки задаёт серии, а фактор столбца — горизонтальную ось. Если линии расходятся, эффект одного фактора зависит от уровня другого. В журнале команд INTROWS и INTCOLS задают оси матрицы. INTSEP выводит выбранные пары отдельно.

              Чтобы проверить линейные модели, включите «Линейные модели и ANOVA» и раскройте «Графики остатков». Выберите отдельные графики или включите «Четыре в одном». На графике остатков и расчётных значений ищите систематическую кривизну и изменение разброса. График по порядку соединяет остатки и помогает увидеть дрейф между опытами. Столбец после GORDER или GFOURPACK задаёт порядок наблюдений. Craft сортирует опыты по этому столбцу, помещает пропуски в конец и нумерует позиции на оси. GVARIABLE показывает остатки по значениям выбранных переменных. RTYPE 1, 2 или 3 выбирает обычные, стандартизованные или удалённые студентизированные остатки.

              Раскройте «Сохранение результатов», чтобы записать выбранные характеристики в новые столбцы. Для расчётных значений, остатков, коэффициентов и других диагностик включите линейные модели. Повторный расчёт добавляет новую группу столбцов с увеличенным номером. Результаты динамического анализа записываются в первую строку каждого опыта, остальные строки группы остаются пустыми.

              В команде ROBUST указывайте диагностики выбранной модели сразу после ASN, AMEANS, ASLOPES или ASTDS. Например, после ASN добавьте FITS C12, а после AMEANS — FITS C13, каждую подкоманду на отдельной строке.
              """,
              example: """
              ROBUST C5 C6 = C1-C4 C1*C2;
                HIGHER;
                TSN;
                TMEANS;
                GSN;
                AMEANS;
                ASN;
                DOE;
                SNRATIO C10;
                MEANS C11.
              """),
        .init(craft: "Прогноз по плану Тагути", minitab: "Predict Taguchi Results",
              craftMenu: "Статистика → Планирование экспериментов → Тагути",
              minitabMenu: "Stat → DOE → Taguchi", command: "OAPREDICT",
              instructions: """
              Для прогноза из меню сначала выполните анализ с включённым параметром «Линейные модели и ANOVA». На том же листе выберите по одному уровню каждого фактора. Отчёт показывает оценку характеристик отклика при этих настройках.

              Для примера в журнале сначала выполните ROBUST из предыдущей статьи. Перед знаком равенства укажите рассчитанные характеристики C10 и C11, после него повторите факторы и взаимодействие. В LEVELS перечислите значения в порядке C1–C4. PFITS сохраняет прогноз отношения сигнал/шум в C12 и прогноз среднего в C13. Сравните несколько сочетаний и проверьте выбранное в подтверждающем опыте.
              """,
              example: """
              OAPREDICT C10 C11 = C1-C4 C1*C2;
                LEVELS "Liquid" 118 392 0.06;
                PFITS C12 C13.
              """),
        .init(craft: "Диаграмма прогнозных моделей", minitab: "Model Diagram",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Predictive Analytics Module → Response Optimizer", command: "MDIAGRAM",
              instructions: """
              Укажите сохранённые модели разных откликов с одного листа. Каждая ссылка содержит тип модели и её номер в проекте. В примере InjectionProcess номер 1 относится к разным семействам: Random Forests для Fill State, MARS для Extra Weight и TreeNet для Strength.

              В таблице «Модели» проверьте отклики, ссылки и сохранённые оценки качества. R² приведён в процентах, как и доля ошибок классификации. Метод проверки указан рядом с оценкой, если он доступен в модели.

              В «Диапазонах переменных» видны предикторы каждого отклика, их уровни или числовой диапазон и пропуски. «Столбец» показывает адрес на исходном листе. ID показывает порядковый номер предиктора в диаграмме. Этот номер зависит от порядка выбранных моделей. Сортировка строк по важности его сохраняет.

              Средняя важность рассчитана по всем выбранным моделям. Если модель не использует предиктор, его вклад равен нулю. Если модель использует предиктор, но оценка важности недоступна, итоговая ячейка пуста.

              Чтобы вывести выбранные результаты, добавьте TMODEL, TVARIABLE или GIMPORTANCE. Например, GIMPORTANCE 50 выводит диаграмму для верхней половины предикторов с положительной важностью. GIMPORTANCE 0 выводит все предикторы, включая предикторы с нулевой важностью.
              """,
              example: """
              MDIAGRAM "classification_random_forest|1" "mars_regression|1" "regression_treenet|1".
              """),
        .init(craft: "Оптимизация прогнозных откликов", minitab: "Response Optimizer",
              craftMenu: "Прогнозная аналитика → Оптимизация прогнозных откликов", minitabMenu: "Predictive Analytics Module → Response Optimizer", command: "GOPT",
              instructions: """
              Для одного отклика откройте отчёт сохранённой прогнозной модели и нажмите «Оптимизировать отклик». Для нескольких выберите отклики и сохранённые модели, затем нажмите «Построить диаграмму». В отчёте диаграммы выберите «Оптимизировать отклики».

              Задайте цели, допустимые границы, веса и важность. Для классификации отметьте целевые классы. Раскройте ограничения, чтобы сузить диапазон предиктора, зафиксировать значение или выбрать допустимые уровни.

              В «Параметрах поиска» выберите динамическую или эвристическую стратегию, если есть предикторы с пропусками в обучении. Укажите, для каких предикторов рассматривать пропуски. Поиск можно ограничить временем или числом итераций. Чтобы завершить его раньше, включите остановку при достижении порога совместной желательности. Для заданного лимита при выключенном пороге поиск продолжается до лимита.

              В командах сессии для нескольких откликов сначала создайте MDIAGRAM. Номер после model_diagram| берите из отчёта диаграммы. Для одного отклика можно указать ссылку на сохранённую модель.

              Запишите цели и границы в порядке моделей диаграммы. В GOAL число 1 означает минимум, 2 — целевое значение, 3 — максимум. OPTCLASS задаёт класс, вероятность которого оптимизируется. IMPORTANCE задаёт относительную важность откликов. В HOLD используйте колонку ID из диаграммы. Одно числовое значение фиксирует предиктор, два задают интервал. Для категориального предиктора перечислите допустимые уровни.

              Если модель поддерживает пропуски и в исходных данных предиктор имел пропуски, запросите прогноз при фиксированном пропуске. Для числового предиктора используйте HOLD 2 *, для категориального — HOLD 1 "". Номер предиктора берите из диаграммы. В таблице ограничений такой параметр отображается как «Пропуск».

              Чтобы поиск сам рассмотрел пропуски, добавьте MISSALLOW 1 для динамического поиска или MISSALLOW 2 для эвристического. В Craft первый режим подбирает сочетания пропусков и заполненных значений, второй проверяет замену одного значения на пропуск или обратно за шаг. После MISSALLOW можно указать ID нужных предикторов в PREDICTORS. В поиск попадают только предикторы с пропусками в обучении и без явного ограничения HOLD.

              В примере с InjectionProcess Machine фиксируется на уровне 4. Границы для остальных предикторов берутся из листа. В таблице решения сравните настройки предикторов, прогнозы откликов и совместную желательность от 0 до 1. Для классификации таблица прогнозов показывает предсказанный моделью класс и сумму вероятностей классов из OPTCLASS. В таблице классов есть вероятность каждого класса и отметка о его включении в цель.

              В профиле прогнозных откликов выберите предиктор, например Mold Temperature, и измените его значение. Для числового предиктора перетащите вертикальный маркер на графике, передвиньте ползунок или введите число. Остальные предикторы сохраняют текущие настройки. Таблица пересчитает прогнозы и желательность, а график покажет изменение выбранного показателя по допустимым значениям предиктора. В «Настройках графика» отдельно включаются уведомление и автосохранение при улучшении лучшей строки таблицы. Даже при выключенном автосохранении текущую комбинацию можно добавить кнопкой «Сохранить настройки». Чтобы снова применить комбинацию, выберите её строку под графиком. Режим «Все кривые» показывает рядом профили предикторов для всех откликов. Тире означает, что предиктор не входит в модель отклика. В настройках графика можно скрыть кривые совокупной желательности, а в режиме «Все кривые» — отдельные отклики и строки индивидуальной желательности. Кнопка «Прогноз» создаёт отдельный отчёт для текущих значений со всеми вероятностями классов и желательностью. Для линейной модели с доступной оценкой погрешности отчёт показывает 95%-е интервалы. TSOLUTION задаёт число строк, IMPSHOW определяет видимые предикторы. При NODEFAULT запросите профиль подкомандой GICECURVE.

              TSOLUTION 3 запрашивает три разных решения в порядке убывания желательности. IMPSHOW 2 оставляет в таблице два наиболее важных предиктора. IMPSHOW -1 выводит все предикторы, а IMPSHOW 0 скрывает предикторы с нулевой важностью. Добавьте SSOL, затем NUMSOL 2 и WORKSHEET "Оптимум", чтобы сохранить первые два решения со всеми предикторами на новом листе. Если все предикторы фиксированы, доступно одно решение.

              Для расчёта по готовым строкам задайте столбцы активного листа в PREDICTORS в порядке ID из диаграммы. В SDATA укажите выходные столбцы. Для нескольких откликов первый столбец хранит совместную желательность. Далее для каждого отклика идут отдельная желательность, прогноз и вероятности классов для классификации. Для одного отклика ряд начинается с индивидуальной желательности. Входные столбцы должны иметь одинаковую длину.
              """,
              example: """
              GOPT "model_diagram|1";
                GOAL 3 1 3;
                MINACCEPT 0 0 300;
                TARGET 1 0 1600;
                MAXACCEPT 1 2 1600;
                IMPORTANCE 1 1 3;
                OPTCLASS "classification_random_forest|1" "Nominal";
                HOLD 7 4;
                STOPRULE;
                  SEARCHES 40.
              """),
        .init(craft: PredictiveResponseOptimizer.predictionTitle, minitab: "Multiple Response Prediction",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Session Commands → Model-Based Commands", command: "MMPREDICT",
              instructions: """
              Перечислите столбцы откликов с сохранёнными моделями одного семейства на активном листе. Для одной проектной модели можно указать ссылку, например "multiple_regression|1". KPREDICTORS задаёт значения в порядке первого появления предикторов в перечисленных моделях.

              В примере с InsulationProperties_model.MWX отклики Strength, Density и Insulation занимают C12, C11 и C10. Для ковариаты MeasTemp можно указать значение через KCOVARIATES или использовать среднее из сохранённой модели. CONFIDENCE задаёт уровень доверия в процентах. ITYPE 0 строит двусторонний интервал, -1 оставляет нижнюю границу, 1 оставляет верхнюю. TITLE задаёт заголовок таблицы.

              В отчёте сравните прогнозы, стандартные ошибки и доступные границы интервалов. Значения исходного листа сохраняются. Для записи прогноза в столбцы используйте PREDICT по каждой модели.
              """,
              example: """
              MMPREDICT C12 C11 C10;
                KPREDICTORS "Formula2" 98.4848 100 45;
                KCOVARIATES 21.4875;
                CONFIDENCE 95;
                ITYPE 0.
              """),
        .init(craft: AutomaticRegression.title, minitab: "Discover Best Model (Continuous Response)",
              craftMenu: "Прогнозная аналитика → Автоматическое машинное обучение",
              minitabMenu: "Predictive Analytics Module → Automated Machine Learning", command: "ATREGRESS",
              instructions: """
              Укажите числовой отклик и распределите предикторы по типам. В примере C1 содержит результат измерения, C2 — непрерывный предиктор, C3 — категорию. CVTEST 5 задаёт пять блоков перекрёстной проверки, а SMODEL сохраняет модель для следующих команд.

              В таблице «Выбор модели» сравните показатели на проверочных данных. При выборе по R² лучше большее значение, при выборе по MAD — меньшая средняя абсолютная ошибка. Чтобы посмотреть другого кандидата, откройте в навигаторе отдельный отчёт победителя и нажмите «Выбрать альтернативную модель». Для прогноза по сохранённому победителю используйте ARTPREDICT.
              """,
              example: """
              ATREGRESS;
                RESPONSE C1;
                CONTINUOUS C2;
                CATEGORICAL C3;
                CVTEST 5;
                SMODEL.
              """),
        .init(craft: "Выбрать альтернативную модель регрессии", minitab: "Select an Alternative Model",
              craftMenu: "Навигатор → Отчёт модели-победителя → Выбрать альтернативную модель",
              minitabMenu: "Predictive Analytics Module → Automated Machine Learning", command: "ARTMODEL",
              instructions: """
              В сводном отчёте ATREGRESS найдите в таблице «Выбор модели» победителя и кандидата для сравнения. Затем в навигаторе откройте отдельный отчёт победителя, например «Линейная регрессия». Если при поиске модель была сохранена, в её отчёте доступна кнопка «Выбрать альтернативную модель». Нажмите её и укажите семейство. Для случайного леса выберите Random Forests, затем «Существующая модель» и номер варианта. Сверьте параметры и нажмите «Показать результаты».

              В командной строке ARTMODEL 1; RF 2. открывает второй вариант случайного леса из первого сохранённого результата ATREGRESS. Сначала убедитесь, что этот вариант есть в таблице подбора параметров. Номер варианта и номер сохранённой модели для прогноза могут различаться.

              ARTPREDICT обращается к победителю исходного поиска. Для прогноза по выбранному лесу используйте RRPREDICT с номером сохранённого леса. Сравнивайте прогнозы на одинаковых значениях предикторов.
              """),
        .init(craft: AutomaticClassification.title, minitab: "Discover Best Model (Binary Response)",
              craftMenu: "Прогнозная аналитика → Автоматическое машинное обучение",
              minitabMenu: "Predictive Analytics Module → Automated Machine Learning", command: "ATCLASS",
              instructions: """
              Выберите отклик с двумя значениями и укажите, какое из них считается событием. В примере отклик находится в C3, событие обозначено числом 1, C1 — непрерывный предиктор, C2 — категория. ROC задаёт выбор по площади под ROC-кривой.

              Сравните кандидатов в таблице «Сравнение моделей». Для ROC AUC лучше большее значение. Доля ошибок зависит от порога классификации, а Log loss оценивает вероятности. SMODEL сохраняет победителя для прогноза командой ACTPREDICT.
              """,
              example: """
              ATCLASS;
                RESPONSE C3;
                EVENT 1;
                CONTINUOUS C1;
                CATEGORICAL C2;
                ROC;
                SMODEL.
              """),
        .init(craft: "Частичная зависимость для непрерывного отклика", minitab: "Partial Dependence Plots (Continuous Response)",
              craftMenu: "Отчёт TreeNet → Графики одного предиктора или Графики двух предикторов",
              minitabMenu: "Discover Best Model (Continuous Response) → One-Predictor Plots / Two-Predictor Plots",
              command: "ARGOPART / ARGTPART",
              instructions: """
              Для команд нужна сохранённая модель ATREGRESS, у которой победил TreeNet, и её исходный лист. Первый аргумент — номер модели. ARGOPART строит отдельный график для каждого перечисленного предиктора. ARGTPART принимает пары столбцов в порядке X, Y. Для двух числовых предикторов CONTOUR строит контур, SURFACE — поверхность. Можно указать оба варианта.

              По вертикали показан усреднённый прогноз при заданном значении предиктора. На парном графике смотрите, меняется ли эффект первого предиктора при изменении второго.
              """,
              example: """
              ARGOPART 1 C2 C3.
              ARGTPART 1 C2 C3;
                CONTOUR.
              """),
        .init(craft: "Частичная зависимость для двоичного отклика", minitab: "Partial Dependence Plots (Binary Response)",
              craftMenu: "Отчёт TreeNet → Графики одного предиктора или Графики двух предикторов",
              minitabMenu: "Discover Best Model (Binary Response) → One-Predictor Plots / Two-Predictor Plots",
              command: "ACGOPART / ACGTPART",
              instructions: """
              Используйте сохранённую модель ATCLASS с победителем TreeNet. Сначала укажите её номер, затем столбцы предикторов с исходного листа. Для ACGTPART передавайте столбцы парами X, Y. В примере C1 и C4 — два числовых предиктора модели 1.

              По вертикали отложена половина логарифма шансов события. Положительные значения соответствуют шансам события больше единицы, отрицательные — меньше единицы. Эта ось выражена в логарифмической шкале.
              """,
              example: """
              ACGOPART 1 C1 C4.
              ACGTPART 1 C1 C4;
                SURFACE;
                CONTOUR.
              """),
        .init(craft: CARTRegression.classificationTitle, minitab: "CART Classification",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "CTREE",
              instructions: "Выберите категориальный отклик и предикторы. Задайте критерий разбиения и способ проверки."),
        .init(craft: CARTRegression.title, minitab: "CART Regression",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "RTREE",
              instructions: "Выберите числовой отклик, предикторы и настройки построения дерева."),
        .init(craft: "Выбрать альтернативное дерево", minitab: "Select Alternative Tree",
              craftMenu: "Отчёт CART Classification", minitabMenu: "CART Classification results", command: "IECTREE",
              instructions: "Выберите число конечных узлов. Craft создаст отдельный отчёт по выбранному дереву."),
        .init(craft: TreeNetClassification.menuTitle + " · Построить модель", minitab: "Fit Model",
              craftMenu: "Прогнозная аналитика → " + TreeNetClassification.menuTitle,
              minitabMenu: "Predictive Analytics Module → TreeNet Classification", command: "BCTREE",
              instructions: "Укажите категориальный отклик, предикторы и настройки проверки модели."),
        .init(craft: TreeNetClassification.predictorMenuTitle, minitab: "Discover Key Predictors",
              craftMenu: "Прогнозная аналитика → " + TreeNetClassification.menuTitle,
              minitabMenu: "Predictive Analytics Module → TreeNet Classification", command: "BCTREE …; BOTTOM.",
              instructions: "Откройте «Отбор предикторов». Задайте режим отбора и сравните качество моделей по шагам."),
        .init(craft: TreeNetRegression.menuTitle + " · Построить модель", minitab: "Fit Model",
              craftMenu: "Прогнозная аналитика → " + TreeNetRegression.menuTitle,
              minitabMenu: "Predictive Analytics Module → TreeNet Regression", command: "BRTREE",
              instructions: "Укажите числовой отклик, предикторы и настройки проверки модели."),
        .init(craft: TreeNetRegression.predictorMenuTitle, minitab: "Discover Key Predictors",
              craftMenu: "Прогнозная аналитика → " + TreeNetRegression.menuTitle,
              minitabMenu: "Predictive Analytics Module → TreeNet Regression", command: "BRTREE …; BOTTOM.",
              instructions: "Задайте режим исключения и число предикторов на шаг. Проверьте выбранную модель по отчёту."),
        .init(craft: RandomForestClassification.menuTitle, minitab: "Random Forests Classification",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "RCFOREST",
              instructions: "Выберите категориальный отклик, предикторы и параметры выборки и леса."),
        .init(craft: RandomForestRegression.menuTitle, minitab: "Random Forests Regression",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "RRFOREST",
              instructions: "Выберите числовой отклик, предикторы и параметры выборки и леса."),
        .init(craft: "Прогноз по сохранённому случайному лесу", minitab: "Random Forests Regression Prediction",
              craftMenu: "Вид → Команды сессии", minitabMenu: "Command Line", command: "RRPREDICT",
              instructions: """
              В отчёте регрессии случайного леса нажмите «Прогноз» и выберите лист. В режиме «Столбцы листа» проверьте соответствие предикторов. Если имена повторяются, выберите столбец по номеру. Для расчёта нужны столбцы одинаковой длины хотя бы с одной строкой. Если длины различаются, форма покажет номера столбцов и число строк. Учитываются и пропуски в конце, если они входят в сохранённую длину столбца.

              Нажмите «Рассчитать». Прогноз появится в новом столбце Fit. При повторном расчёте Craft подберёт свободное имя, например Fit_1. Чтобы проверить до трёх наблюдений без добавления столбца, выберите «Отдельные значения». Пустое поле означает пропуск. Результаты появятся в таблице «Прогноз».

              Откройте проект с сохранённой моделью регрессии. После RRPREDICT укажите номер сохранённого леса. Номер кандидата в таблице выбора и номер модели в проекте могут различаться. Для прогноза по победителю исходного поиска используйте ARTPREDICT с номером результата ATREGRESS.

              Каждая строка KPREDICTORS задаёт одно наблюдение. Введите значения в порядке предикторов модели. Для данных из столбцов используйте CPREDICTORS вместо KPREDICTORS и добавьте TPREDICTION для вывода таблицы.

              Чтобы записать прогноз для всех 1 616 строк исходного листа Illness-RF3, проверьте, что столбец C10 свободен. Выполните три строки
              RRPREDICT 3;
                CPREDICTORS C1-C8;
                SFIT C10.
              В C10 появятся прогнозы. Для строки 288 с пропуском в C1 модель использует медиану 8, прогноз составит примерно 21,708. Если C10 уже занят, укажите другой свободный столбец.

              В примере для Illness-RF3.MPX и Illness-RF3.sigmatab сохранён лес с номером 3. В таблице «Прогноз» получатся примерно 16,499 и 44,318. Для Illness-RF2.MPX замените первую строку на «RRPREDICT 2;» и оставьте оба набора значений. Ожидаются примерно 16,513 и 43,515.
              """,
              example: """
              RRPREDICT 3;
                KPREDICTORS 6 0 0 0 0 0 0 0;
                KPREDICTORS 10 1 1 0 1 0 1 0.
              """),
        .init(craft: MARSRegression.title, minitab: "MARS Regression",
              craftMenu: "Прогнозная аналитика", minitabMenu: "Predictive Analytics Module", command: "MARS",
              instructions: """
              Выберите числовой отклик и предикторы. Задайте число базисных функций, порядок взаимодействий и способ проверки.
              В сохранённом отчёте из MPX график выбора модели отмечает выбранное число базисных функций. Диаграмма важности показывает вклад предикторов, а график прогнозов сравнивает расчётные и фактические значения отдельно для обучения и проверки, если она проводилась.
              """),
    ]
}
