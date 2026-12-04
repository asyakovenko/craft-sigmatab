# Craft SigmaTab для macOS

Собственный исходный код Craft SigmaTab распространяется по [лицензии MIT](LICENSE). Сторонние зависимости сохраняют собственные лицензии; например, ZIPFoundation распространяется по MIT с отдельным уведомлением об авторских правах. Лицензия кода не предоставляет автоматически права на чужие данные, товарные знаки, изображения и другие материалы.

## Сборка из исходного кода

Для приложения нужны macOS 14 или новее и Xcode с Swift 6. Swift Package Manager загрузит ZIPFoundation при первой сборке. Из корня репозитория (если Xcode установлен в другой папке, скорректируйте путь):

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
macOS/build-app.sh
open 'dist/macOS/Craft SigmaTab.app'
```

Сборка создаёт приложение с локальной подписью; это не подписанный Apple Developer ID и не нотариально заверенный установщик. Проверки можно запустить командой `swift test --package-path macOS`. Часть проверок сравнивает результаты с внешними образцами Minitab и пропускается без них; сами образцы и учебные материалы в репозиторий не включены. Подробный пример настройки переменных для таких проверок приведён ниже.

Некоторые ссылки в документации ведут на локальные материалы автора и недоступны в другом окружении. Публичные источники указаны рядом с ними там, где они использовались.

Нативное приложение на SwiftUI и AppKit открывает листы MWX и MTW, табличные данные MPX и MPJ, книги XLSX, CSV, TSV и проекты `.sigmatab`. В таблице можно менять ячейки двойным щелчком. Меню «Правка листа» управляет строками, столбцами и листами. Попарные средние, разности и наклоны сохраняются в выбранные столбцы или на отдельный лист. В приложении доступны описательная статистика, гистограмма, три варианта t-теста, критерии Манна–Уитни, Краскела–Уоллиса и Фридмана, медианный тест Муда, критерий знаков, одновыборочный критерий Уилкоксона и критерий серий, однофакторная и полностью вложенная ANOVA, линейная регрессия, общая линейная модель с фиксированными, в том числе вложенными, факторами, смешанная линейная модель с одиночным и пакетным прогнозом, нормальная пригодность процесса, контрольные карты I–MR, X̄–R, X̄–S, P, NP, C, U, карты Лейни P′ и U′, карты редких событий G и T и диагностика разброса для карт P и U. Линейная регрессия и общая линейная модель поддерживают веса наблюдений. В панели «Команды сессии» можно выполнить непараметрические команды и вернуться к их истории. Калькулятор и команда `LET` работают с числами, текстом, датами и временем. Результат можно сохранить в столбце, ячейке или константе активного листа. Формулы столбцов и констант можно сохранять в проекте и пересчитывать автоматически или вручную. Результаты сохраняются вместе с данными и параметрами, а после правки входного листа прежний расчёт получает отметку.

Бинарная регрессия поддерживает связи logit, normit и gompit, двоичный отклик с частотами и числа событий и испытаний. Для одного числового предиктора можно построить линию вероятности и доверительные границы из формы анализа или командой `BFIT`. Поддерживаемые формулы и константы из MWX и MPX можно перенести в `.sigmatab`.

Команды `ONET`, `PAIR`, `TWOT` и `TWOSAMPLE` выполняют одновыборочный, парный и двухвыборочный t-тесты. Результат остаётся в истории проекта, а `SPVALUE` и `SCONF` записывают p-value и границы интервала на лист. Гистограмма, график отдельных значений и диаграмма размаха доступны в параметрах анализа и через графические подкоманды. [Синтаксис и перенос графиков](docs/craft-sigmatab-macos.md#команды-сессии)

«Одновыборочный Z-тест» и команда `ONEZ` рассчитывают доверительные интервалы и проверяют среднее при заданном стандартном отклонении генеральной совокупности. По исходным данным строятся гистограмма, график отдельных значений и диаграмма размаха. [Одновыборочный Z-тест](docs/craft-sigmatab-macos.md#одновыборочный-z-тест)

«Проверка нормальности» и команда `NORMTEST` рассчитывают критерии Андерсона — Дарлинга, Райана — Джойнера и Колмогорова — Смирнова. Нормальный вероятностный график показывает опорные процентили и восстанавливается после открытия сохранённого расчёта. [Проверка нормальности](docs/craft-sigmatab-macos.md#проверка-нормальности)

«Сравнение пуассоновских интенсивностей» и команда `TWORATE` сравнивают две интенсивности при общей или разной длительности наблюдений. Поддерживаются сложенные данные, частоты, сводный ввод, точный условный критерий и Z-тест. [Сравнение пуассоновских интенсивностей](docs/craft-sigmatab-macos.md#сравнение-пуассоновских-интенсивностей)

«Интенсивность событий по Пуассону» и команда `ONERATE` оценивают частоту событий, рассчитывают интервалы и выполняют точный тест или нормальное приближение. Поддерживаются столбцы подсчётов и частот, сводные числа и длительности наблюдений. [Интенсивность событий по Пуассону](docs/craft-sigmatab-macos.md#интенсивность-событий-по-пуассону)

«Оценка и проверка одной дисперсии» и команда `ONEV` рассчитывают доверительные интервалы и тесты Бонетта и χ² по числовым столбцам. По сводным данным доступен χ². [Оценка и проверка одной дисперсии](docs/craft-sigmatab-macos.md#оценка-и-проверка-одной-дисперсии)

«Сравнение двух дисперсий» и команда `TWOVARIANCES` оценивают отношение дисперсий или стандартных отклонений методами Бонетта, Левена или F-тестом. Доступны сводный график с доверительными интервалами, гистограммы и график наблюдений. [Сравнение двух дисперсий](docs/craft-sigmatab-macos.md#сравнение-двух-дисперсий)

«Проверка равенства дисперсий» и команда `VARTEST` сравнивают группы по одному или нескольким факторам либо по отдельным столбцам. Поддерживаются множественные сравнения, критерии Левена и Бартлетта, F-тест, интервалы и запись результатов в столбцы. [Проверка равенства дисперсий](docs/craft-sigmatab-macos.md#проверка-равенства-дисперсий)

Команды `BOXPLOT` и `INDPLOT` и одноимённые по назначению формы строят диаграммы размаха и графики отдельных значений по группам. Графики и таблицы можно сохранить в MPX. [Параметры и пример](docs/craft-sigmatab-macos.md#диаграмма-размаха-и-график-отдельных-значений)

«Интервальный график» и `INTPLOT` строят средние и интервалы для числовых измерений или дат. Доступны группировка, настройка сетки и порядка панелей, наложение переменных, общая шкала, частоты, интервалы Бонферрони, объединённая дисперсия и границы по стандартной ошибке. [Интервальный график](docs/craft-sigmatab-macos.md#интервальный-график)

«Оценка и проверка одной доли» и команда `PONE` рассчитывают интервалы и проверяют гипотезы по сводным числам или двоичным столбцам. Включены методы Блейкера, Клоппера–Пирсона, Уилсона, Агрести–Коулла и Вальда. [Оценка и проверка одной доли](docs/craft-sigmatab-macos.md#оценка-и-проверка-одной-доли)

«Сравнение двух долей» и команда `PTWO` принимают два столбца, общий столбец с метками групп или число событий и испытаний. Результат включает оценку разности долей, доверительный интервал, Z-тест и точный критерий Фишера при нулевой разности в H₀. [Сравнение двух долей](docs/craft-sigmatab-macos.md#сравнение-двух-долей)

При открытии MPX сохраняются исходная история команд, поддерживаемые таблицы результатов и документы графиков. Приложение отображает столбчатые диаграммы, тепловые карты, частотные гистограммы и поддерживаемые квартильные диаграммы размаха с сохранёнными усами и выбросами. Исходные документы графиков проходят через `.sigmatab` и возвращаются при экспорте MPX. [Импорт и экспорт MPX](docs/craft-sigmatab-macos.md#экспорт-проекта-minitab)

Форма «Транспонирование столбцов» меняет местами строки и столбцы. Команды `DEFINE`, `DIAGONAL` и `TRANSPOSE` создают и преобразуют матрицы листа. [Пример с кварталами и матрицами](docs/craft-sigmatab-macos.md#транспонирование-столбцов-и-матриц)

«Стебель и листья» показывает распределение числового столбца с одной цифрой на каждое наблюдение. Поддерживаются группы, выбор шага и отдельные строки для выбросов. [Форма и команды STEM](docs/craft-sigmatab-macos.md#стебель-и-листья)

В форме «Гистограмма» можно выбрать один или несколько числовых столбцов, задать границы интервалов и разбить графики по группам. Для обычной частотной гистограммы с более чем десятью наблюдениями автоматический расчёт выбирает округлённый шаг по алгоритму, сверённому с Minitab. В консоли те же настройки задаются через `HISTOGRAM`, `CUTPOINT` и `SEPARATE`. Экспорт MPX сохраняет границы и частоты в документах графика. При повторном открытии Craft SigmaTab показывает сохранённый график. [Проверка экспорта гистограммы](docs/craft-sigmatab-macos.md#экспорт-проекта-minitab)

«Тепловая карта» в меню анализа и команда `HMAP` строят карту по данным листа. Новая карта сохраняется в MPX вместе с командой, значениями ячеек и ссылками на исходные столбцы.

«Столбчатая диаграмма», `NCHART` и поддерживаемые формы `CHART` строят диаграммы по категориям. Ряды располагаются рядом или с накоплением. Новые диаграммы сохраняются в MPX со значениями и ссылками на исходные столбцы.

«Диаграмма Парето» и команда `PARETO` ранжируют дефекты по частоте либо весу и показывают накопленную долю. При наличии столбца группировки результаты доступны по каждой группе.

«Карта последовательности» и `RUNCHART` показывают измерения, средние или медианы подгрупп и четыре теста на неслучайность. MPX сохраняет наблюдения, результаты тестов и команду, из которых Craft SigmaTab восстанавливает карту.

«Карта CUSUM», «Карта EWMA» и «Карта скользящего среднего» отслеживают небольшие сдвиги процесса по индивидуальным измерениям или средним подгрупп. Команды `CUSUM`, `EWMACHART` и `MACHART` поддерживают целевое или историческое среднее и историческое σ. `VMASK` и нативная форма строят двухстороннюю CUSUM с маской на выбранной подгруппе. Экспорт MPX сохраняет команду и таблицы точек с границами и сигналами. [Сверка с примерами Minitab](docs/craft-sigmatab-macos.md#карты-cusum-и-ewma)

«Зонная контрольная карта» и `ZONE` распределяют средние по зонам, накапливают баллы и отмечают сигналы. Доступны четыре настраиваемых веса и сброс после сигнала. [Сверка на SteelBarLength](docs/craft-sigmatab-macos.md#зонная-контрольная-карта)

«Карта обобщённой дисперсии» и `GENVAR` строят карту совместной вариабельности нескольких показателей по подгруппам, в том числе с исторической матрицей ковариаций. [Сверка на PlasticSheets](docs/craft-sigmatab-macos.md#карта-обобщённой-дисперсии)

Карта T² Хотеллинга и `TSQUARED` показывают совместные сдвиги средних у отдельных наблюдений или подгрупп. `TSGV` даёт рядом T² и обобщённую дисперсию подгрупп. [Сверка на SoftwareSales и PlasticSheets](docs/craft-sigmatab-macos.md#карты-t²-хотеллинга)

Многомерная карта EWMA и `MEWMA` отслеживают небольшие совместные сдвиги. Вес и целевой ARL задаются в форме и командах. [Сверка на BowlConsistency](docs/craft-sigmatab-macos.md#многомерная-карта-ewma)

Старые проекты MPJ можно открыть через меню «Файл → Открыть…». Из них переносятся листы с числовыми, текстовыми столбцами и датами, а также доступная история команд. Импорт проверен на 33 публичных проектах. [Примеры MPJ](docs/craft-sigmatab-macos.md#импорт-старых-проектов-mpj)

«Файл → Экспортировать лист Minitab…» записывает активный лист в MWX с типами данных, пропусками, константами и порядком категорий. Формулы экспортируются как рассчитанные значения. [Сверка экспорта ShippingData](docs/craft-sigmatab-macos.md#экспорт-листа-minitab)

«Файл → Экспортировать проект Minitab…» создаёт MPX с листами, константами, историей и поддерживаемыми таблицами. Простой числовой отчёт переносится как таблица показателей. [Сверка проекта с двумя листами](docs/craft-sigmatab-macos.md#экспорт-проекта-minitab)

Регрессия Пуассона поддерживает логарифмическую, корневую и тождественную связи, факторы, взаимодействия и прогноз среднего числа событий. Команда `GZLM` запускает бинарные и пуассоновские модели и может сохранить оценки и остатки в столбцы листа. Команда `PREDICT` применяет сохранённую модель к столбцам или заданным значениям. Для линейной регрессии и поверхности отклика она рассчитывает доверительный и предиктивный интервалы, учитывает вес новых наблюдений и сохраняет границы на лист. В форме прогноза и в `PREDICT` можно выбрать уровень доверия и двусторонний интервал либо одну границу.

При открытии MWX или MPX приложение восстанавливает поддерживаемые сохранённые модели бинарной регрессии (Logit, Normit, Gompit) и Пуассона (Log, Sqrt, Identity). Откройте модель в «Результатах», чтобы рассчитать прогноз по сохранённым коэффициентам и ковариации. Форма подставляет сохранённые уровень доверия и тип интервала. Модель и прогноз можно сохранить в проекте `.sigmatab`. «Прогноз по столбцам» рассчитывает строки исходного листа и записывает выбранные показатели в новые столбцы. Экспорт в MWX и MPX сохраняет исходные модели и поддерживаемые подгонки из Craft SigmaTab. [Проверка переноса модели](docs/craft-sigmatab-macos.md#перенос-бинарной-регрессии-и-регрессии-пуассона-в-mwx-и-mpx)

В разделе «Временные ряды» доступны графики временных рядов с группами и панелями, лаги, разности, скользящее среднее, простое и двойное экспоненциальное сглаживание, анализ тренда с прогнозом по четырём моделям, сезонная декомпозиция, оценка ARIMA с заданными порядками, автоматический подбор модели ARIMA, расширенный тест Дики — Фуллера, преобразование Бокса — Кокса, ACF, PACF и CCF.

В разделе «Планирование экспериментов» создаются и анализируются двухуровневые факторные планы. Поддерживаемые определения плана подставляют факторы и служебные столбцы. Двухуровневые и общие полные планы сохраняются при экспорте MWX и MPX. Команды `FFDESIGN` и `FFACTORIAL` создают план и рассчитывают эффекты, коэффициенты, ANOVA и диагностику для непрерывного отклика. Поддерживаемые подогнанные двухуровневые модели тоже сохраняются в MWX и MPX и доступны для `PREDICT`. Прогноз из проекта `.sigmatab` также поддерживает многоуровневые планы, блоки и двоичный отклик. [Проверка прогнозов](/Users/ayakovenko/Documents/REA/Minitab-22/20261125-analysis-components/stored-general-full-factorial/research.md) [Пример и порядок работы](docs/craft-sigmatab-macos.md#анализ-факторного-плана)

В меню «Статистика → Планирование экспериментов → Быстрый план эксперимента» укажите число и типы факторов и цель эксперимента. Мастер создаёт двухуровневые и общие полные факторные планы, центральные композиционные и определяющие отсеивающие планы, а также split-plot для трудноизменяемых факторов. Задайте уровни, число повторов и имя отклика. На листе появятся план в случайном порядке и пустой столбец для измерений. Мастер также создаёт планы смесей и Тагути.

Команда `SPDESIGN` и форма «Факторные планы → Двухуровневый план с трудноизменяемыми факторами» создают полные и дробные split-plot из каталога Minitab 22.6. Повторы целых участков и подучастков задаются отдельно. Выходной лист хранит столбец WholePlots и роли факторов. Отчёт выводит генераторы и смешение эффектов. Специализированный анализ `SPFACTORIAL` остаётся в плане разработки.

В меню «Факторные планы → Определить собственный факторный план» свяжите столбцы существующего листа с двухуровневым, общим полным или split-plot планом. Можно указать столбцы порядка, типа точки, блоков и целых участков или добавить недостающие столбцы. Факторы, отклики и строки остаются на исходном листе. Команды `CFFD`, `CGFD` и `CSPD` поддерживают то же определение в сессии. Роли, уровни и группировка целых участков сохраняются в SigmaTab и MPX.

Выбор оптимального плана доступен в разделах «Факторные планы» и «Поверхности отклика». В сессии используется `OPTDES` с `FACMODEL` или `RESMODEL`. Можно отобрать опыты, дополнить или улучшить план и оценить заданный набор. Для поверхности отклика доступен также критерий расстояния. Индикатор сохраняет кратность выбранных опытов. `DESIGN` переносит выбранные строки с ролями плана на отдельный лист, а исходные кандидаты остаются на месте.

В меню «Статистика → Планирование экспериментов → Планы смесей» доступны симплекс-центроидный, симплекс-решётчатый план и план крайних вершин. Те же генераторы доступны через `SCDESIGN`, `SLDESIGN` и `EVDESIGN`. Можно задать суммы, границы компонентов, линейные ограничения для крайних вершин, процессные переменные, центр, осевые точки и повторы. Лист хранит метаданные плана при сохранении в SigmaTab, MWX и MPX. На оригинальном FondueRecipe.MWX сверены 18 опытов для двух температур. На примере Quick Designs Acceptance сверено число опытов. Точные настройки оригинального мастера и открытие экспорта в Windows Minitab требуют проверки. «Определить собственный план смеси» назначает компоненты, процессные переменные или количество смеси и роли столбцов на существующем листе. Границы и линейные ограничения сохраняются вместе с планом. При необходимости Craft создаёт столбцы порядка, типов точек и блоков и записывает параметры плана. На CSV FondueRecipe без метаданных восстановлены 18 опытов, связанные ограничения и расчёт MIXREG. «Выбор оптимального плана смеси» и команда `OPTDES` выбирают, дополняют и оценивают наборы опытов. Доступны D-критерий для модели Шеффе, критерий расстояния, случайный или последовательный старт, обмен опытов и метод Фёдорова. Индикатор выделяет выбранные строки, а `DESIGN` с `COPY` сохраняет план на отдельный лист. Выбор по D-критерию для факторных планов и поверхностей отклика остаётся в плане. Диаграмма плана смеси и команды `SIMPLEX` и `SPSIMP` показывают исходные опыты на треугольных осях с границей плана. Доступны отдельные тройки, матрица срезов четырёх компонентов, панели процессных уровней и количеств смеси, подписи типов, порядка и повторов. Craft восстанавливает диаграммы из таблиц MPX. Анализ смеси и команда `MIXREG` подбирают модели Шеффе, рассчитывают ANOVA, диагностику остатков и прогноз. Доступны доли и псевдокомпоненты, блоки, процессные переменные и количество смеси. Модель сохраняется в .sigmatab. График отклика смеси строится из меню или командой `TRACE` по модели, сохранённой через `MIXREG` и `DESIGN`. Доступны направления Кокса и Пипела, опорная смесь по центру вершин, строке или координатам, границы и фиксированные уровни. Craft восстанавливает график из сохранённых таблиц MPX. Контуры и вращаемые поверхности доступны из меню и через `MIXCONTOUR` и `MIXSURFACE` по сохранённой модели `MIXREG DESIGN`. Для смесей можно сравнить несколько уровней процессных переменных на общей шкале и показать границу области плана на контуре. Craft восстанавливает графики из таблиц MPX. Наложенный контур из меню и команда `MIXOVER` показывают область, где прогнозы до десяти откликов удовлетворяют заданным пределам. Выберите отклики из сохранённых моделей `MIXREG DESIGN`, задайте пары нижних и верхних границ и выберите три компонента или две числовые процессные переменные. Оптимизатор откликов смеси и команда `MROPT` подбирают состав и уровни процесса с учётом суммы и ограничений компонентов. Можно задать цели, веса и важность откликов, просмотреть интерактивные профили и сохранить желательность опытов в новый столбец через `DSTORE`. «Факторные графики смеси» строят наблюдаемые средние по процессным переменным через `MAIN`, `INTERACT` и `FFCUBE`. Для взаимодействий доступна полная матрица. Кубический график показывает средние в вершинах или сочетания уровней без отклика. Результаты восстанавливаются из .sigmatab и MPX в Craft. FMEANS и MFFCUBE остаются в плане. Пошаговый отбор, автоматическое исключение коллинеарных членов и модельный столбец Minitab остаются в плане.

В меню «Статистика → Планирование экспериментов → Тагути» и командой `OADESIGN` можно создать статический или динамический план. Доступны 21 ортогональный массив, числовые и текстовые уровни, выбор столбцов массива, оценимость выбранных взаимодействий и сигнальный фактор. Быстрый мастер создаёт статический план и столбец отклика. Факторные и сигнальные столбцы сохраняются в SigmaTab, MWX и MPX. В Craft проверено повторное открытие исходных GolfBall.MWX и BasilGrowth.MWX с метаданными плана. Собственный план Тагути задаётся на основе существующих столбцов. Анализ `ROBUST` рассчитывает S/N, таблицы откликов, линейные модели и ANOVA. Прогноз доступен в меню по модели текущего листа и через `OAPREDICT` по сохранённым столбцам характеристик. Модели Тагути сохраняются в .sigmatab. Проверка их переноса в проект Minitab для Windows остаётся в плане.

Планы Плакетта — Бермана поддерживают 2–47 факторов, числовые и текстовые уровни, повторы, блоки и центральные точки. Команда `PBDESIGN` даёт доступ ко всем 11 размерам базовой матрицы, от 8 до 48 опытов с шагом 4. Команда `SCREEN` и форма анализа отсеивающего плана подставляют исходные уровни и поддерживают проверку кривизны и отбор членов. Лист с определением плана переносится через MWX и MPX. [Порядок работы и сверка с Minitab](docs/craft-sigmatab-macos.md#план-плакетта--бермана)

Craft SigmaTab создаёт определяющие отсеивающие планы (DSD) для 2–48 непрерывных или двухуровневых категориальных факторов. В форме категориальные уровни можно задавать числами и текстом. Команда `DSDESIGN` принимает текстовые уровни в кавычках. План и уровни факторов переносятся через MWX и MPX. Форма анализа и команда `SCREEN` поддерживают линейные члены, квадраты, взаимодействия, ковариаты, автоматический отбор и графики стандартизованных эффектов. Поддерживаемые модели работают с `PREDICT` и переносятся вместе с планом. [Сверка с Minitab](docs/craft-sigmatab-macos.md#определяющий-отсеивающий-план)

Для двоичного отклика DSD выберите форму анализа числа событий и испытаний или команду `BSCREEN`. Доступны логит, нормит, гомпит, явные члены модели, автоматический отбор и прогноз в исходных единицах. [Сверка Pretzel Color](docs/craft-sigmatab-macos.md#двоичный-отклик-в-отсеивающем-плане)

Форма «Анализ поверхности отклика» и команда `RSREG` оценивают квадратичную модель непрерывного отклика. При импорте поддерживаемых центральных композиционных планов и планов Бокса — Бенкена приложение подставляет факторы и уровни. В отчёте доступны коэффициенты, группированные суммы квадратов, проверка адекватности, графики остатков и прогноз. Из рассчитанной или импортированной модели можно построить контурный график и 3D-поверхность. Поддерживаемые модели с непрерывными факторами можно открыть из файла Minitab, применить для прогноза и экспортировать обратно в MWX или MPX. [Проверка на SealStrength](docs/craft-sigmatab-macos.md#анализ-поверхности-отклика)

Команда `REGRESS` строит линейную регрессию по непрерывным и категориальным предикторам, включая степени и взаимодействия. Она поддерживает веса, подгонку через начало координат и преобразование Бокса — Кокса с заданным λ. В форме линейной регрессии и в командах доступны пошаговый отбор, прямой отбор, обратное исключение и выбор по AICc или BIC. Прямой отбор с проверкой поддерживает тестовую выборку и перекрёстную проверку. Итоговая модель доступна следующей команде `PREDICT`. [Проверка отбора](docs/craft-sigmatab-macos.md#отбор-членов-линейной-регрессии)

«Лучшие подмодели» и команда `BREG` сравнивают лучшие наборы числовых предикторов каждого размера. Можно задать обязательные предикторы и включить расширенные статистики. Таблица сохраняется в проекте и при экспорте в MPX. [Сверка с примером Minitab](docs/craft-sigmatab-macos.md#лучшие-подмодели)

Команда `GLM` подгоняет общую линейную модель с фиксированными факторами, ковариатами, вложением факторов и весами. В сессии можно запросить скорректированные средние и F-тесты, сохранить матрицу плана и применить модель в `PREDICT`. Экспорт MWX и MPX сохраняет поддерживаемые модели GLM для прогнозов и сравнений после повторного открытия. [Сверка на LightOutput](docs/craft-sigmatab-macos.md#перенос-общей-линейной-модели-в-mwx-и-mpx)

Команда `REML` строит смешанную модель со случайными перехватами, наклонами и взаимодействиями факторов. Доступны REML и ML, тесты Кенварда–Роджера и Саттертуэйта, веса, перекрёстные и вложенные группы, тесты BLUP, скорректированные средние и сохранение остатков, матриц плана и ковариаций. `PREDICT` рассчитывает условные и маргинальные прогнозы с границами интервалов и записывает их в лист. [Сверка на Alfalfa](docs/craft-sigmatab-macos.md#смешанная-линейная-модель)

Команда `COMPARE` сравнивает средние уровней в сохранённых общих линейных и смешанных моделях. Доступны попарные сравнения, сравнения с контролем, таблица групп и график интервалов.

После подгонки смешанной модели откройте «Статистика → Дисперсионный анализ → Модель со смешанными эффектами → Факторные графики» или выполните `FACPLOT`. Графики показывают маргинальные средние для фиксированных членов и условные средние для случайных. При выборе всех членов взаимодействия вне модели строятся по исходным наблюдениям. Подогнанная модель Craft и графики сохраняются в MPX и SigmaTab для повторного открытия в Craft.

«Линия регрессии» и команда `FITLINE` строят линейную, квадратичную или кубическую модель по одному предиктору. Доступны десятичные логарифмы, доверительная и предиктивная полосы, диагностика остатков и экспорт графиков через `GSAVE`. [Сверка на ParticleBoard](docs/craft-sigmatab-macos.md#линия-регрессии)

Поддерживаемые модели линейной регрессии открываются из MWX и MPX и используются для прогнозов и графиков. Сохранённую модель можно перенести между этими форматами вместе с листом. [Сверка на ThermalEnergyTest](docs/craft-sigmatab-macos.md#линейная-регрессия-и-прогноз)

«Оптимизация отклика» подбирает значения факторов для одной или нескольких линейных моделей с одного листа. Для каждого отклика можно выбрать цель и задать границы, вес и важность. В результате доступны прогнозы, интервалы и интерактивный профиль желательности. [Примеры оптимизации](docs/craft-sigmatab-macos.md#оптимизация-отклика)

«План поверхности отклика» создаёт центральные композиционные планы и планы Бокса — Бенкена. Можно настроить блоки, центральные точки, повторения, числовые и текстовые категории и порядок опытов. Для центрального композиционного плана можно задать дробную факторную часть и расположение осевых точек. Те же планы создаются командами `CCDESIGN` и `BBDESIGN`. Экспорт в MWX и MPX сохраняет определение плана вместе с данными. [Примеры создания и экспорта](docs/craft-sigmatab-macos.md#создание-плана-поверхности-отклика)

Для двоичного отклика форма анализа и команда `BFFACTORIAL` оценивают модель по числу событий и испытаний. В отчёте доступны связь logit, normit или gompit, анализ девианса, критерии согласия, эффекты и диагностика. [Пример FoodSpoilage](docs/craft-sigmatab-macos.md#двоичный-отклик-в-факторном-плане)

Форма «Общий полный факторный план» и команда `FDESIGN` создают все комбинации заданных числовых и текстовых уровней. Доступны повторы, блоки на повторах и воспроизводимый случайный порядок опытов. [Пример с тремя факторами по три уровня](docs/craft-sigmatab-macos.md#общий-полный-факторный-план)

Для непрерывного отклика в многоуровневом плане форма анализа и команда `GFACTORIAL` рассчитывают кодированные коэффициенты, скорректированные суммы квадратов, диаграмму Парето и диагностику. [Пример плана 2 × 3 × 5](docs/craft-sigmatab-macos.md#анализ-общего-полного-факторного-плана)

Для двоичного отклика в многоуровневом плане команда `BGFACTORIAL` и нативная форма рассчитывают модель logit, normit или gompit, девианс по членам, критерии согласия, отношения шансов и диагностику. [Пример двоичного отклика](docs/craft-sigmatab-macos.md#двоичный-отклик-в-общем-полном-факторном-плане)

Факторные модели рассчитывают скорректированные средние и вероятности для выбранных уровней и взаимодействий. Значения можно записать на лист через `SMEANS`. [Пример FoodSpoilage](docs/craft-sigmatab-macos.md#скорректированные-средние-факторных-моделей)

Для пригодности процессов по данным о дефектах доступны биномиальный и пуассоновский отчёты, контрольные карты с диагностикой, доверительные интервалы и команды `BCAPA` и `PCAPA`.

В «Статистика → Тесты эквивалентности» доступны одновыборочный, двухвыборочный, парный и перекрёстный тест 2×2. Команда `TOST` принимает абсолютные и относительные границы, односторонние гипотезы и альтернативный доверительный интервал. Для независимых выборок доступны раздельные столбцы, общий столбец с группами и сводные данные. Подкоманда `PAIRED` использует полные пары по строкам. Тест 2×2 принимает четыре столбца по последовательностям либо столбец с последовательностью и два столбца периодов. Он показывает эффекты переноса, воздействия и периода, а также профили пар, отклики и средние по периодам. Для двух выборок доступны разность и отношение средних, в том числе с логарифмическим преобразованием. На SnackBagSeal, CatFoodProtein, ContactLensCleaner и StomachAcid совпали опубликованные разности, интервалы и p-значения. Craft восстанавливает результаты из SigmaTab и MPX.

Запуск собранного приложения на macOS 14 и новее с Apple Silicon.

```bash
open 'dist/macOS/Craft SigmaTab.app'
```

Сборка и тесты из корня репозитория.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
macOS/build-app.sh
MINITAB_SAMPLES="$HOME/Documents/REA/Minitab-22" \
MINITAB_MIXTURE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/mixture-design" \
MINITAB_EQUIVALENCE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/one-sample-equivalence" \
MINITAB_EQUIVALENCE_TWO_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/two-sample-equivalence" \
MINITAB_EQUIVALENCE_PAIRED_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/paired-equivalence" \
MINITAB_EQUIVALENCE_CROSSOVER_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/crossover-equivalence" \
MINITAB_TAGUCHI_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/taguchi-design" \
MINITAB_LEGACY_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/legacy-formats" \
MINITAB_MTW_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/mtw-import" \
MINITAB_LEGACY_OBJECT_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/legacy-worksheet-objects" \
MINITAB_LEGACY_DOE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/legacy-factorial-designs/samples" \
MINITAB_EXERCISES="$HOME/Downloads/Lean 6 Sigma/Упражнения GB" \
MINITAB_RDD_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/distribution-analysis-routing" \
MINITAB_CONTROL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/control-charts" \
MINITAB_ATTRIBUTE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/attribute-charts" \
MINITAB_RARE_EVENT_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/rare-event-charts" \
MINITAB_ORDINAL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/ordinal-logistic-regression" \
MINITAB_NOMINAL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/nominal-logistic-regression" \
MINITAB_NONLINEAR_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/nonlinear-regression" \
MINITAB_PLS_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/partial-least-squares" \
MINITAB_STABILITY_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/stability-study" \
MINITAB_REGRESSION_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/linear-regression" \
MINITAB_FITTED_LINE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/fitted-line" \
MINITAB_LOGISTIC_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/binary-logistic-regression" \
MINITAB_BINARY_LINE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/binary-fitted-line" \
MINITAB_POISSON_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/poisson-gzlm" \
MINITAB_STORED_MODEL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/stored-model-import" \
MINITAB_STORED_LINK_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/stored-model-links" \
MINITAB_STORED_INTERVAL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/stored-prediction-interval" \
MINITAB_BATCH_PREDICTION_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/generalized-batch-prediction" \
MINITAB_ANOVA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/one-way-anova" \
MINITAB_GLM_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/general-linear-model" \
MINITAB_NESTED_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/nested-fixed-model" \
MINITAB_MIXED_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/mixed-effects-model" \
MINITAB_RANK_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/rank-tests" \
MINITAB_BLOCK_MEDIAN_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/block-and-median-tests" \
MINITAB_ONE_SAMPLE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/one-sample-nonparametrics" \
MINITAB_PCA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/principal-components" \
MINITAB_FACTOR_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/factor-analysis" \
MINITAB_CLUSTER_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/hierarchical-clustering" \
MINITAB_KMEANS_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/k-means" \
MINITAB_DISCRIMINANT_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/discriminant-analysis" \
MINITAB_ITEM_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/item-analysis" \
MINITAB_CORRESPONDENCE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/correspondence-analysis" \
MINITAB_MCA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/multiple-correspondence-analysis" \
MINITAB_SERIES_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/series-correlations" \
MINITAB_MOVING_AVERAGE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/moving-average" \
MINITAB_TSPLOT_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/time-series-plot" \
MINITAB_TREND_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/trend-analysis" \
MINITAB_SES_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/single-exponential-smoothing" \
MINITAB_DES_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/double-exponential-smoothing" \
MINITAB_DECOMP_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/decomposition" \
MINITAB_WINTERS_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/holt-winters" \
MINITAB_ARIMA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/arima" \
MINITAB_AUTO_ARIMA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/automatic-arima" \
MINITAB_ATTRIBUTE_CAPABILITY_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/attribute-capability" \
MINITAB_NONPARAMETRIC_CAPABILITY_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/nonparametric-capability" \
MINITAB_NONNORMAL_CAPABILITY_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/nonnormal-capability" \
MINITAB_NORMAL_CAPABILITY_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/normal-capability" \
MINITAB_JOHNSON_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/johnson-transformation" \
MINITAB_BWCAPA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/between-within-capability" \
MINITAB_BWSIXPAC_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/between-within-sixpack" \
MINITAB_SIXPACK_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/normal-sixpack" \
MINITAB_NNSIXPACK_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/nonnormal-sixpack" \
MINITAB_DCAPA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/individual-distribution-identification" \
MINITAB_ATCAPA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/automated-capability" \
MINITAB_MULTIPLE_CAPABILITY_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/multiple-variable-capability" \
MINITAB_GAGE_RR_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/crossed-gage-rr" \
MINITAB_NESTED_GAGE_RR_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/nested-gage-rr" \
MINITAB_ATTRIBUTE_GAGE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/attribute-gage-analytic" \
MINITAB_ATTRIBUTE_AGREEMENT_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/attribute-agreement" \
MINITAB_EXPANDED_GAGE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/expanded-gage-rr" \
MINITAB_FACTORIAL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/factorial-analysis" \
MINITAB_STORED_FACTORIAL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/stored-factorial-model-transfer" \
MINITAB_RESPONSE_SURFACE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/response-surface-designs" \
MINITAB_DSD_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/definitive-screening" \
MINITAB_DSD_SELECTION="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/definitive-screening-selection" \
MINITAB_SCREEN_EFFECTS="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/screening-effects" \
MINITAB_PB_SCREENING="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/plackett-burman-analysis" \
MINITAB_MIXED_DSD_MATRIX="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/definitive-screening-mixed/observed-range.jsonl" \
MINITAB_BINARY_SCREEN_EFFECTS="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/binary-screening-effects" \
MINITAB_BINARY_DSD_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/binary-definitive-screening" \
MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/response-surface-export" \
MINITAB_RESPONSE_OPTIMIZER_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/response-optimizer" \
MINITAB_BINARY_FACTORIAL_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/binary-factorial-analysis" \
MINITAB_VARIABLE_ACCEPTANCE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/variables-acceptance-sampling" \
MINITAB_MPX_GRAPH_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/mpx-graph-transfer" \
MINITAB_FISHBONE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/fishbone" \
MINITAB_PARETO_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/pareto-chart" \
MINITAB_MEWMA_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/multivariate-ewma-chart" \
MINITAB_HOTELLING_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/hotelling-control-chart" \
MINITAB_GENVAR_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/generalized-variance-chart" \
MINITAB_ZONE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/zone-chart" \
MINITAB_WEIGHTED_CHART_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/small-shift-control-charts" \
MINITAB_RUN_CHART_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/run-chart" \
MINITAB_ONE_VARIANCE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/one-variance" \
MINITAB_TWO_VARIANCES_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/two-variances" \
MINITAB_EQUAL_VARIANCE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/equal-variances" \
MINITAB_INTERVAL_PLOT_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/interval-plot" \
MINITAB_ONE_POISSON_RATE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/one-poisson-rate" \
MINITAB_TWO_POISSON_RATE_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/two-poisson-rates" \
MINITAB_ONE_Z_SAMPLES="$HOME/Documents/REA/Minitab-22/20261125-analysis-components/one-sample-z" \
  swift test --package-path macOS
```

[Архитектура, оценка интерфейса и границы проверки](docs/craft-sigmatab-macos.md) · [Подключение локального MCP](docs/craft-sigmatab-macos.md#локальный-mcp) · [Индекс команд Minitab](docs/minitab-command-index.tsv)

## Параметры и профили

Через «Вид → Панели инструментов» включайте стандартную панель, команды листа и панели анализов и планов экспериментов. Кнопки открывают соответствующую форму или выполняют действие над листом. При первом запуске видны стандартная панель и панель листа. Выбор панелей сохраняется при перезапуске.

Через «Вид → Настроить» меняйте состав и порядок кнопок встроенных панелей, включайте подписи и создавайте собственные панели. Личные меню появляются в пункте «Мои команды». Для команды можно назначить сочетание ⌘⌥ с латинской буквой или цифрой. Изменения применяются после нажатия «Применить» и сохраняются в настройках приложения.

В «Файл → Параметры» можно задать папки документов и сценариев, параметры импорта текста и показатели описательной статистики. Состояние сохраняется между запусками. Параметры импортируемого текста действуют при открытии CSV, TSV, TXT и DAT. Excel использует настройку заголовков как начальный выбор в форме импорта. Сохранённые настройки диалогов в существующих проектах имеют приоритет над новыми значениями по умолчанию.

«Файл → Управление профилями» включает несколько профилей одновременно. Если настройка задана в нескольких активных профилях, используется значение из верхнего. Профили можно копировать из текущего набора настроек, переименовывать и переносить между установками Craft файлами `.sigmaprofile`.

## Открытие из хранилища

В меню «Файл → Открыть из хранилища» выберите «Проект» или «Лист», затем укажите файл в системном окне macOS. Для OneDrive используется источник, подключённый в Finder. Проекты MPX, MPJ и SigmaTab открываются как рабочие копии. Сохранение такой копии запрашивает путь. Листы MWX, MTW, Excel XLSX и текстовые данные добавляются в открытый проект. Добавление листов можно отменить.

## Защита проекта паролем

В «Файл → Защита файла» укажите пароль из 1–15 символов с учётом регистра. Сохраните проект как `.sigmatab`, чтобы зашифровать листы, результаты и отчёты. При открытии зашифрованного проекта Craft запросит пароль. Для снятия защиты введите текущий пароль, нажмите «Снять пароль» и сохраните проект.

Копия `.sigmatab`, созданная через «Сохранить как…», защищена тем же паролем. Экспорт в MPX, MWX, CSV или TSV создаёт файл без пароля. Копия `.sigmatab` через MCP сохраняет защиту, а изменение пароля завершает ранее выданный доступ. Совместимость с защищёнными MPX проверяется отдельно.

## Получение внешних данных

В «Правка → Связи листа → Получить внешние данные» выберите сохранённый файл, лист и диапазон. Например, `R2C1:R5C3` переносит строки 2–5 из первых трёх столбцов, а `C2` берёт весь второй столбец. Пустой диапазон означает весь лист. Укажите начальный столбец назначения и выберите замену содержимого либо дописывание в конец каждого столбца. Перенос можно отменить одним действием.

Craft считывает сохранённые значения из XLSX, файлов Minitab, незашифрованных проектов SigmaTab, CSV, TSV, TXT и DAT. В XLSX и текстовых файлах диапазон отсчитывается от первой строки источника. Данные после переноса обновляются повторным вызовом команды.

## Связи листов

Откройте «Правка → Связи листа → Управление связями». Выберите сохранённый файл, задайте лист источника, диапазон и начальный столбец назначения. Связь может заменять данные или дописывать их. Для нескольких связей приоритет от 1 до 32 задаёт порядок обработки изменений.

После запуска Craft переносит данные из выбранного диапазона при изменении его значений. Повторная запись файла с теми же значениями не вызывает повторного дописывания. В том же окне связь можно изменить, приостановить, запустить или удалить. Определение связи и отметка о последнем переносе хранятся в проекте `.sigmatab`. После повторного открытия проекта используйте «Запустить» для нужной связи.

Чтобы вставить связь из Excel для Mac, скопируйте прямоугольный диапазон из сохранённой книги XLSX. В Craft выберите первый столбец назначения и нажмите «Правка → Вставить связь». Craft прочитает этот диапазон из книги и будет обновлять его после сохранения изменений в Excel.

## Помощник анализа измерительных систем

Через «Помощник → Анализ измерительных систем (MSA)» можно подготовить лист для перекрёстного Gage R&R или бинарных атрибутивных оценок. В листе оценок сохраняется номер испытания после перемешивания. Укажите два эталонных значения и выберите категорию годных образцов в форме анализа. Отчёт считает долю совпадений отдельно для каждой оценки, выводит результаты по испытаниям и экспертам и показывает направления ошибок.

В исследовании Gage R&R можно указать ширину допуска или границы, а также историческое стандартное отклонение процесса. Отчёт включает компоненты вариации и оценку достаточности числа деталей, операторов и повторений.

В командной сессии те же расчёты доступны как `XGAGERR` и `XATGAGE`. У `XGAGERR` передайте `PARTS`, `OPERATORS` и `RESPONSE`. При необходимости задайте `SIGMA`, `TOLERANCE` или границы `LSPEC` и `USPEC`. У `XATGAGE` передайте `APPRAISERS`, `TRIALS`, `SAMPLES`, `RESPONSE` и `ATTRIBUTE` со столбцом эталона и значением годного образца, например `ATTRIBUTE C5 "Годный"`. В `GAWORKSHEET` подкоманда `TRIAL C5` записывает номер испытания.

## Помощник анализа пригодности

В «Помощник → Анализ пригодности процесса» выберите полный анализ для измерений в порядке сбора или экспресс-анализ для индивидуальных измерений без временного порядка. Полный анализ учитывает подгруппы и показывает контрольные карты. Оба сценария оценивают общую пригодность и проверяют нормальность. Преобразование Бокса — Кокса применяется после явного выбора и успешной проверки нормальности преобразованных данных.

Для доли дефектных изделий выберите биномиальный анализ. Для нескольких возможных дефектов на единицу выберите анализ Пуассона. Укажите размеры подгрупп и допустимую частоту. Отчёт содержит контрольную карту, доверительный интервал и проверку относительно заданного максимума.

Файлы MTB поддерживают `XCapa` для полного анализа и `XOCapa` для экспресс-анализа. Пишите каждую подкоманду на отдельной строке. Для полного анализа после `Baseline` используйте `OneColumn C1 5` или `RSubgroups C1-C5`. Для экспресс-анализа используйте `Response C1`. Затем задайте хотя бы один предел `LSpec` или `USpec`. При необходимости укажите `Target` и `BoxCox`.

```text
XBCapa;
  Baseline C2 C1;
  Maximum 20.
```

`XBCapa` принимает максимум в процентах дефектных изделий. `XPCapa` принимает максимум в дефектах на единицу, например `Maximum 0.03`. Подкоманда `Laney` включает карту P′ или U′ и также доступна в форме помощника.


## Импорт из ODBC

В меню «Файл → Запрос к базе данных (ODBC)» выберите настроенный источник или откройте файл `.dsn` с именем зарегистрированного драйвера. Для соединения нужны установленный менеджер ODBC, драйвер для macOS и настроенный доступ к базе. В форме можно выбрать таблицу или представление, поля и условие `WHERE`. Результат добавляется справа от данных на активном листе. Регистрацию источников и драйверов выполняют средствами установленного менеджера ODBC.

Тот же импорт доступен в командной панели и файлах Exec. В примере команда обновляет C5 и C6 по результату одного запроса SELECT. Без `COLUMNS` импорт добавит новые столбцы справа.

```text
ODBC;
CONNECT "DSN=QualityRead;";
SQLSTRING "SELECT measurement, measured_at FROM readings";
COLUMNS 5:6.
```

История сохраняет запрос и имя источника. Для повторяемого подключения храните параметры доступа в настройках источника ODBC.

## Эталон на Python

Пакет для локального чтения листов Minitab и расчёта статистики. Его можно вызывать как Python-библиотеку или из командной строки. [Разбор Minitab 22.6 и численные сверки](docs/minitab-22-evidence.md).

## Запуск

Нужны Python 3.11+ и `uv`. Запустите команды из папки проекта.

```bash
uv sync --locked
samples="$HOME/Documents/REA/Minitab-22"
uv run --locked minitab-compatible inspect "$samples/Reports.MPX" --rows 3
uv run --locked minitab-compatible one "$samples/FamilyEnergyCost.MWX" "Energy Cost" --null 200
uv run --locked minitab-compatible paired "$samples/RestingHeartRate.MWX" Before After
uv run --locked minitab-compatible two "$samples/HospitalComparison.MWX" Rating --groups Hospital A B
uv run --locked minitab-compatible capability "$samples/PistonRingDiameter.MWX" Diameter \
  --subgroup-size 5 --lsl 73.95 --usl 74.05
MINITAB_SAMPLES="$samples" uv run --locked python -m unittest discover -s tests -v
```

На этом Mac можно запустить компонент из исходников с уже установленным SciPy в Anaconda.

```bash
PYTHONPATH=src /opt/anaconda3/bin/python -m minitab_compatible one \
  "$HOME/Documents/REA/Minitab-22/FamilyEnergyCost.MWX" "Energy Cost" --null 200
```

В анализе столбец можно указать по имени или номеру `C1`, `C2` и т. д. Для нескольких листов укажите `--sheet 1`, `--sheet 2` и т. д. Для двух независимых столбцов передайте `--other`, для равных дисперсий — `--equal-variance`. У t-тестов настраиваются `--confidence` и `--alternative`. Вывод — JSON с оценкой, интервалом, t, степенями свободы и p-value без округления.

```python
from minitab_compatible.analysis import one_sample_t
from minitab_compatible.worksheet import load_workbook

workbook = load_workbook("FamilyEnergyCost.MWX")
result = one_sample_t(workbook.sheets[0].numeric("Energy Cost"), null_mean=200)
print(result["p_value"], result["confidence_interval"])
```

## Поддержка пакета Python

- Импорт читает числовые и текстовые столбцы и помечает даты отдельным типом. Даты возвращаются как исходные числовые значения Minitab без календарного преобразования. Пропуски в числах и незаполненные позиции возвращаются как `None`. Исходный файл открывается только для чтения.
- Импорт показывает сохранённые объекты вне текущей поддержки. Анализ работает с данными листа. Оформление, исполнение истории и формул, восстановление DOE, результатов, графиков и сохранение MWX/MPX требуют отдельной реализации.
- Нормальная оценка пригодности поддерживает две границы спецификации и подгруппы одинакового размера по соседним строкам. Внутригрупповое стандартное отклонение вычисляется объединением дисперсий с поправкой `c4`. Вывод включает `Cp`, `Cpk`, `Pp` и `Ppk`.
- Ограничения импорта для текущего пакета — 32 МиБ для ZIP, 64 МиБ для объявленного распакованного содержимого, 2 048 элементов и 1 000 000 ячеек. Архивные записи не извлекаются в файловую систему.

Наборы данных поставщика и упражнения в репозиторий не входят. Для тестов с официальными файлами укажите их папку через `MINITAB_SAMPLES`. Ссылки на источники и SHA-256 проверенных файлов находятся в [отчёте и результатах прогонов](docs/minitab-22-evidence.md).
