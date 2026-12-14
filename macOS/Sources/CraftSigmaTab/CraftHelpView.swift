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
        var example: String? = nil
        var examplePage: URL? = nil
        var examplePageTitle: String? = nil

        var id: String { command }
        var title: String { "\(craft) (\(minitab))" }

        func matchesExactly(_ query: String) -> Bool {
            [craft, minitab, command].contains { $0.localizedStandardCompare(query) == .orderedSame }
        }

        func matches(_ query: String) -> Bool {
            let searchableText = [title, craftMenu, minitabMenu, command].joined(separator: " ")
            return query.split(whereSeparator: \.isWhitespace).allSatisfy {
                searchableText.localizedStandardContains(String($0))
            }
        }
    }

    @State private var search = ""

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let exact = Self.entries.filter { $0.matchesExactly(query) }
        let entries = exact.isEmpty ? Self.entries.filter { $0.matches(query) } : exact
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
            if let repository = URL(string: "https://gitverse.ru/ayakovenko/craft-sigmatab") {
                Divider()
                HStack {
                    Text("Алексей Яковенко")
                        .textSelection(.enabled)
                    Spacer()
                    Link("Репозиторий", destination: repository)
                    Link("Issues", destination: repository.appendingPathComponent("issues"))
                    Text("Почта пока не указана")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding()
            }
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

    private static let entries: [Entry] = [
        .init(craft: "Новый проект, лист и отчёт", minitab: "New Project, Worksheet, Report",
              craftMenu: "Файл → Создать", minitabMenu: "File → New", command: "File → New",
              instructions: """
              Выберите «Файл → Создать → Проект» или нажмите ⇧⌘N, чтобы начать новую работу. Если в текущем проекте есть несохранённые изменения, программа предложит сохранить их перед закрытием.

              Выберите «Файл → Создать → Лист» или нажмите ⌘N, чтобы добавить пустой лист в текущий проект. Если проект не открыт, программа создаст новый проект с листом. Новый лист станет активным; существующие листы и отчёты сохранятся. Добавление листа в открытый проект можно отменить через меню «Правка».

              Выберите «Файл → Создать → Отчёт», чтобы добавить пустой отчёт. Чтобы сохранить проект целиком, используйте «Файл → Сохранить»; экспорт листа или проекта в формат Minitab выбирается отдельно.

              В отчёте через «Таблица или график» можно добавить отдельно графики ECDF, рассеяния с распределениями и диаграммы рассеяния по интервалам. При нескольких панелях добавляются все панели результата. Для сохранения такого отчёта используйте .sigmatab: экспорт отдельных графиков отчёта в MPX пока недоступен.
              """),
        .init(craft: "Открытие и сохранение проекта (.MPX, .MWX, .sigmatab)", minitab: "Open and Save Project",
              craftMenu: "Файл → Открыть… / Сохранить", minitabMenu: "File → Open / Save Project", command: "File → Open",
              instructions: """
              Выберите «Файл → Открыть…» или нажмите ⌘O и укажите проект Minitab MPX, лист MWX или проект Craft SigmaTab. Перед заменой текущего проекта сохраните нужные изменения.

              Чтобы продолжить работу в Craft SigmaTab, выберите «Файл → Сохранить» или нажмите ⌘S и сохраните проект в формате .sigmatab. Он содержит книгу и сохранённые результаты проекта. Для отдельного файла используйте «Сохранить как…».

              Команды «Экспортировать лист Minitab…» и «Экспортировать проект Minitab…» создают файлы MWX и MPX соответственно. Проверенные экспортированные проекты MPX пока не открываются в Minitab 22.6. Сохраняйте также .sigmatab, чтобы продолжить работу в Craft SigmaTab.
              """),
        .init(craft: WorkspaceAnalysisMethod.empiricalCDF.rawValue, minitab: "Empirical CDF",
              craftMenu: "Графики → Эмпирическая функция распределения… или Анализ → Метод → Графики → Эмпирическая функция распределения",
              minitabMenu: "Graph → Empirical CDF", command: "ECDF",
              instructions: """
              Выберите один или несколько числовых столбцов или столбцов даты и времени. По оси X откладываются значения, по оси Y — накопленная доля наблюдений не больше соответствующего значения. Для сравнения можно указать до трёх столбцов группировки, частоты, панели или совместить переменные. Для общей оси совмещаемые переменные должны иметь одинаковый тип даты и времени либо быть числовыми. Если форматы даты различаются, Craft использует формат первого столбца. Шкала Y переключается между процентами и вероятностью.

              По умолчанию включена подгонка нормального распределения; выберите «Без подгонки», если нужна только эмпирическая кривая. В исторических параметрах нормального распределения можно оставить оба поля пустыми, задать положительное стандартное отклонение отдельно или указать оба параметра. Заданное среднее без стандартного отклонения пока не поддерживается. Для других семейств отдельные комбинации исторических параметров также могут быть недоступны.

              При включённой подгонке можно добавить линии для процентилей и значений X. Наведите указатель на фактическую точку ECDF, чтобы увидеть её значение и накопленную долю. В форме также доступны отбор строк, настройки осей и опорные линии. После изменения выделения листа проверьте, какие строки используются для анализа; сохранённый набор можно восстановить или заменить текущим.

              Чтобы добавить график в отчёт, откройте «Таблица или график», выберите результат и нажмите «График результата». Сохраните проект как .sigmatab: экспорт отчёта с таким отдельным графиком в MPX пока недоступен, а для открытия проекта нужна версия Craft с поддержкой этого элемента. Совпадение всех настроек и оформления с Minitab ещё проверяется.
              """,
              example: "ECDF C1;\n  CONNECT C2.",
              examplePage: URL(string: "https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/empirical-cdf-plot/before-you-start/example/")),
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
              craftMenu: "Графики → Конструктор графиков", minitabMenu: "Graph", command: "HISTOGRAM",
              instructions: """
              Добавьте гистограмму и назначьте числовой столбец. Например, для времени цикла в C1 выполните HISTOGRAM C1. Если нужно сравнить смены, задайте столбец группировки.

              По горизонтали отложены интервалы значений. Частота показывает число наблюдений в интервале. При сравнении групп смотрите на положение пиков, разброс и асимметрию. Сопоставляйте графики с одинаковыми границами интервалов.
              """),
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
        .init(craft: "Выполнить сценарий Exec", minitab: "Run an Exec", craftMenu: "Файл", minitabMenu: "File", command: "EXECUTE",
              instructions: "Откройте файл .MTB и задайте число повторов. Команды выполняются на активном листе."),
        .init(craft: "Текущий рабочий каталог", minitab: "Current directory",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "Command Line", command: "CD",
              instructions: "Введите CD, чтобы показать текущий каталог. Укажите путь, чтобы сменить его до закрытия проекта. EXECUTE и WSAVE используют этот каталог для относительных путей. Путь с пробелами заключите в кавычки.",
              example: #"CD "Результаты"."#),
        .init(craft: "Сохранить лист из командной строки", minitab: "Save Worksheet",
              craftMenu: "Панель команд или сценарий Exec", minitabMenu: "File → Save Worksheet As", command: "WSAVE",
              instructions: "Введите имя файла в кавычках. По умолчанию сохраняется MWX. Для другого формата добавьте FTYPE и название формата на отдельных строках. XLSX сохраняет книгу Excel со значениями формул. U8CSV и U8TEXT пишут UTF-8, UCSV и UTEXT пишут UTF-16 с меткой кодировки. В CSV поля по умолчанию разделены запятыми, в TXT — табуляцией. FIELD меняет разделитель полей, TDELIMITER задаёт кавычки, DECSP меняет десятичный знак. NOVNAMES убирает заголовки в XLSX и текстовых файлах. Для замены пропусков в текстовом файле добавьте MISSING, затем NUMERIC '*' -99 для чисел или TEXT ' ' 'NA' для текста; исходные маркеры '*' и пробел указываются в кавычках. Другие исходные маркеры и константы пока не поддерживаются. Относительный путь отсчитывается от рабочего каталога команд. Существующий файл с тем же именем заменяется.",
              example: #"WSAVE "План Тагути.MWX"."#),
        .init(craft: WorksheetExternalCommandView.title, minitab: "Execute External Command",
              craftMenu: "Правка → Связи листа", minitabMenu: "Edit → Worksheet Links", command: "AppleScript",
              instructions: "Выберите приложение, поддерживающее AppleScript. Введите одну команду из словаря приложения и нажмите «Выполнить». Если macOS запросит доступ к приложению, подтвердите его. Ответ или ошибка появятся в диалоге. Например, выберите Microsoft Excel и запросите его версию.",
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
              Укажите число управляемых факторов и введите уровни каждого через пробел. В поле «Массив» выберите нужное число опытов. Если хотите сами назначить факторы столбцам массива, укажите номер для каждого фактора. Для расчёта взаимодействий оставьте номера пустыми и введите пары факторов, например A B. В динамическом плане дополнительно задайте числовые уровни сигнального фактора.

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

              На листе GolfBall факторы находятся в C1–C4, расстояния полёта при двух условиях — в C5 и C6. HIGHER задаёт цель «Больше — лучше». В таблице откликов ищите уровни с высоким отношением сигнал/шум. Ранг показывает, у каких факторов разница между уровнями больше. Сравните также средний отклик. DOE сохраняет модели для прогноза из меню. SNRATIO и MEANS записывают рассчитанные характеристики в C10 и C11 для команды OAPREDICT.

              Чтобы сравнить взаимодействия, перечислите нужные пары факторов, например C1*C2, и включите «Графики главных эффектов». В матрице фактор строки задаёт серии, а фактор столбца — горизонтальную ось. Если линии расходятся, эффект одного фактора зависит от уровня другого. В журнале команд INTROWS и INTCOLS задают оси матрицы. INTSEP выводит выбранные пары отдельно.

              Чтобы проверить линейные модели, включите «Линейные модели и ANOVA» и раскройте «Графики остатков». Выберите отдельные графики или включите «Четыре в одном». На графике остатков и расчётных значений ищите систематическую кривизну и изменение разброса. График по порядку помогает увидеть дрейф между опытами. GFOURPACK объединяет четыре диагностических графика в один блок. Укажите столбец после GFOURPACK, чтобы использовать его значения на оси порядка. Графики сравнения с переменными появляются под блоком. RTYPE 1, 2 или 3 выбирает обычные, стандартизованные или удалённые студентизированные остатки.

              Раскройте «Сохранение результатов», чтобы записать выбранные характеристики в новые столбцы. Для расчётных значений, остатков, коэффициентов и других диагностик включите линейные модели. Повторный расчёт добавляет новую группу столбцов с увеличенным номером. Результаты динамического анализа записываются в первую строку каждого опыта, остальные строки группы остаются пустыми.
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
              craftMenu: "Команды сессии", minitabMenu: "Predictive Analytics Module → Response Optimizer", command: "MDIAGRAM",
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
              craftMenu: "Команды сессии", minitabMenu: "Session Commands → Model-Based Commands", command: "MMPREDICT",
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

              В таблице «Выбор модели» сравните показатели на проверочных данных. При выборе по R² лучше большее значение, при выборе по MAD — меньшая средняя абсолютная ошибка. Кнопка «Выбрать альтернативную модель» позволяет открыть отчёт другого кандидата. Для прогноза по сохранённому победителю используйте ARTPREDICT.
              """,
              example: """
              ATREGRESS;
                RESPONSE C1;
                CONTINUOUS C2;
                CATEGORICAL C3;
                CVTEST 5;
                SMODEL.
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
              instructions: """
              Выберите числовой отклик и предикторы. Задайте число базисных функций, порядок взаимодействий и способ проверки.
              В сохранённом отчёте из MPX график выбора модели отмечает выбранное число базисных функций. Диаграмма важности показывает вклад предикторов, а график прогнозов сравнивает расчётные и фактические значения отдельно для обучения и проверки, если она проводилась.
              """),
    ]
}
