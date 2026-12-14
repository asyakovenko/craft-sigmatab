# Как Minitab 22.6 считает и сохраняет результаты

25 ноября 2026 года. Изучена настольная версия 22.6.0.0 для Windows x64. Работа компонентов подтверждена локально на macOS arm64. Основание — статический анализ поставляемых файлов, официальные контрольные примеры и независимый расчёт.

Имена журналов, исходных примеров и снимков в круглых скобках заданы относительно корня локального архива проверок `Minitab-22`. Эти файлы хранятся вне публичного репозитория. Ссылки на открытые материалы ведут на сайты их издателей.

## От листа к статистическому результату

Пользователь выбирает данные на листе, задаёт проверяемую гипотезу и запускает анализ. Например, у парного теста `Before − After` сначала образуются разности по строкам. По этим разностям оцениваются среднее и стандартная ошибка. Статистика t равна разнице между оценкой и гипотетическим значением, делённой на стандартную ошибку. Распределение Стьюдента даёт p-value и критическое значение для доверительного интервала. Для независимых выборок с разными дисперсиями Minitab использует отдельно оценённые дисперсии и дробное число степеней свободы по Уэлчу. [Официальные примеры парного теста](https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/paired-t/before-you-start/example/) · [Двухвыборочный тест](https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/2-sample-t/before-you-start/example/)

### Наблюдения по бинарным файлам

У `Mtb.exe` статически видны импорты `MtbCore.dll`, `MtbDlg.dll` и `libcef.dll`. Порядок запуска и взаимодействие интерфейса с ядром в работающем приложении остаются открытыми. Архив REA по точке входа (`windows-entrypoint-rea.evidence.json`)

В `MtbCore.dll` с SHA-256 `5cc268c91d0bf018a770b076d212a0ba85c9adfc76ad82e2dcfaca41a3e650c3` REA прочитал имена экспортов. Дизассемблирование LLVM внутри границ процедур, заданных PE-таблицей исключений, подтвердило прямые вызовы. Все адреса — виртуальные адреса в статическом образе. Свидетельства REA (`20261125-analysis-components/rea.evidence.json`) · Вызовы с адресами и байтами инструкций (`20261125-analysis-components/mtbcore-static-calls.json`)

| Процедура Minitab | Вход | Вызов `mTCritValue` | Вызов `mTPValue` |
|---|---:|---:|---:|
| Парный тест `CmCmndPair::mComputeAndStoreForEachGroup` | `0x1817964e0` | `0x18179697f` | `0x181796a18` |
| Двухвыборочный тест `CmCmndTWOT::mComputeAndStoreForEachGroup` | `0x181797830` | `0x181798664` | `0x1817986c3` |

Обе процедуры также вызывают `CmCmndStat::mComputeAndStore`. В `mTCritValue` есть переход на экспорт `mTInvCdf` по адресу `0x18090e500`. В `mTPValue` есть вызов адреса `0x18090e204`, который LLVM относит к области `mTCdf`. Экспорты `mMakeDescriptiveStatsTable`, `mMakeEstimationForDiffTable` / `mMakeEstimationForPairedDiffTable` и `mMakeTestTable` указывают на отдельные процедуры построения таблиц. Динамическая последовательность вызовов и обработка всех ветвей оригинала остаются открытыми. Две инструкции перехода (`20261125-analysis-components/shared-t-branches.txt`)

Идентификаторы REA. Полный экспорт — `ev_a82ef8b7f62146540a40edfb597983745f8415a2a5c26d0b4e543d2616bbfe38`. Расчётные процедуры — `ev_46b14c5d5387090bc233e0fe201f4f4819c6877e4a0c0a5a11de2221494bc1fd`. Таблицы — `ev_dfd4ed4bbc3a554c18321c1475b62af9d434eb331591bf23bd1e5d0af9b9bf41` и `ev_cfca7ed29ea27f1f075d8233099f48d8410da3988ccacfef1667ca09cbf4b91c`. Распределение t — `ev_3cda65e3001b01ca04273ccdeffbb76d44a749517df867d4be8b8bff8eb83a2d`.

### Таблицы и сохранённые объекты

В проверенных MWX данные листа хранятся в `sheets/0/sheet.json` в ZIP-контейнере. На лист ссылается запись из `sheet_metadata.json` или `sheet_metadata_20.json`. Числовые значения находятся в `NumericData`, текстовые — в `TextData`. Проверенные файлы с датами используют числовой массив и отдельный тип формата. В упражнениях обнаружено числовое обозначение пропуска `1.23456e30`.

В официальном `Reports.MPX` найден лист `ShippingData` с 319 строками и 6 столбцами, включая две даты. История версий проекта содержит `22.2`. В метаданных — 2 команды и 20 записей истории, в архиве — отдельные файлы графика, фигуры и групп результатов. Импортёр открывает исходный MPX. REA отклонил начинающиеся с `/` имена исходного архива. Для инвентаризации подготовлена копия с относительными именами. SHA-256 содержимого всех восьми файлов совпали с оригиналом. Свидетельство инвентаризации — `ev_4405c05b5a41e7885426802ba13e103810739bb4ff8b890f6b6e7fb49645789d`, страница записей — `ev_3327370c916fca26c4e2d6041af4aa58b18b9343d5fc0fb21b0f02f4cb755752`. [Официальный пример Reports.MPX](https://support.minitab.com/en-us/datasets/getting-started-guide-data-sets/shipping-center-data-minitab-project/) · Имена и хеши элементов (`20261125-analysis-components/Reports-normalized-manifest.json`)

На 21 пользовательском MWX проверено открытие листов. В пяти парах MWX и Excel совпали 384 сохранённые ячейки, расхождений 0. Сопоставление по названиям столбцов на одном известном листе каждого XLSX. Для чисел использованы абсолютная и относительная погрешности `1e-12`. В этой сверке импортёр Python открыл восемь строк `baby_doe.mwx` и сообщил о наличии DOE. Нативный импортёр macOS также восстанавливает факторы и их уровни (см. [анализ факторного плана](craft-sigmatab-macos.md#анализ-факторного-плана)). Локальные результаты и версии библиотек (`20261125-analysis-components/component-results.json`) · Команда сверки (`20261125-analysis-components/verify_analysis.py`)

## Численная сверка

| Проверка | Опубликованный вывод Minitab | Результат компонента |
|---|---|---|
| Семейные расходы, одновыборочный t, H₀ μ = 200 | N = 25, t = 4,23, p = 0,000, ДИ 95% 266,9–394,2 | N = 25, t = 4,23407594, p = 0,000291197, ДИ 266,918582–394,201418 |
| Оценки больниц, тест Уэлча, A − B | 20 + 20, t = 6,31, df = 32,86, p = 0,000, ДИ 95% 14,23–27,77 | 20 + 20, t = 6,31033749, df = 32,86228123, p = 3,9521263 × 10⁻⁷, ДИ 14,228314–27,771686 |
| Пульс до и после, парный t, Before − After | 20 пар, t = 3,02, p = 0,007, ДИ 95% 0,677–3,723 | 20 пар, t = 3,02343399, p = 0,006989194, ДИ 0,677012–3,722988 |
| Диаметр колец, нормальная пригодность, 25 подгрупп по 5 | Cp = 1,66, Cpk = 1,62, Pp = 1,63, Ppk = 1,60 | Cp = 1,658233, Cpk = 1,619231, Pp = 1,634166, Ppk = 1,595731 |

Два значения `0,000` в справке получаются при округлении до трёх знаков. В описании парного примера говорится о 15 участниках, а файл и опубликованная таблица содержат 20 пар. Сверка использует 20 пар. [1-Sample t](https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/1-sample-t/before-you-start/example/) · [2-Sample t](https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/2-sample-t/before-you-start/example/) · [Paired t](https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/basic-statistics/how-to/paired-t/before-you-start/example/) · [Normal Capability Analysis](https://support.minitab.com/en-us/minitab/help-and-how-to/quality-and-process-improvement/capability-analysis/how-to/capability-analysis/normal-capability-analysis/before-you-start/example/)

В наборе NIST NumAcc4 среднее 10 000 000,2 и выборочное стандартное отклонение 0,1 проверены с абсолютной погрешностью `1e-8`. Три t-теста проверены по несокращённым значениям и округлённым границам опубликованных интервалов. Для пригодности процесса внутригрупповое и общее стандартные отклонения рассчитываются раздельно. [NIST NumAcc4](https://www.itl.nist.gov/div898/strd/univ/addinfo/numacc4.html) · [Формулы Minitab для оценки вариации](https://support.minitab.com/en-us/minitab/help-and-how-to/quality-and-process-improvement/capability-analysis/how-to/capability-analysis/normal-capability-analysis/methods-and-formulas/methods/)

## Решение для проекта

В проверенной ревизии jamovi `57027933b2ec5b7853949b83b73be9a90d23545d` штатный загрузчик регистрирует форматы из встроенных модулей. Для MWX и MPX регистраций нет. Для работы с этими файлами понадобился бы отдельный импортёр даже при выборе jamovi как интерфейса. Этот этап использует Python и SciPy для своего импортёра и вычислений. Пакет предоставляет Python API и локальный CLI. Решение о дальнейшем использовании jamovi оставлено открытым. [Регистрация форматов jamovi](https://github.com/jamovi/jamovi/blob/57027933b2ec5b7853949b83b73be9a90d23545d/server/jamovi/server/formatio/__init__.py) · [Модули импорта](https://github.com/jamovi/jamovi/tree/57027933b2ec5b7853949b83b73be9a90d23545d/server/jamovi/server/formatio)

| Вопрос | Статус и граница |
|---|---|
| Как по листу получить t, p-value и интервал | Подтверждено на трёх контрольных примерах. Вызовы общих статистических функций статически подтверждены для двух процедур. |
| Как таблица связана с проектом | Подтверждено по 21 пользовательскому MWX и одному официальному MPX. Проверка пользовательских MPX остаётся открытой. |
| Какие части доступны проекту | Пакет импортирует поддерживаемые листы и рассчитывает пять видов сводок и анализов. Проверки включают ошибки файлов, пропуски, малые выборки и нулевую вариацию. |
| Совместимость за пределами проверенных случаев | Открыты запуск Minitab в Windows, другие методы и варианты формата, восстановление объектов, сохранение и повторное открытие. Отдельные приложения для macOS и браузера на этом этапе не собирались. |

Собранный пакет прошёл 13 тестов на Python 3.12.7 с SciPy 1.18.1 и NumPy 2.5.5. Повторная загрузка SciPy с PyPI оборвалась, поэтому для проверки пакета использованы локальные кэшированные библиотеки этих версий. Прогон контрольных данных также прошёл с SciPy 1.13.1 из установленной Anaconda. Журнал тестов собранного пакета (`20261125-analysis-components/wheel-tests.log`)

### TALLY — таблицы частот

Команда строит отдельную таблицу для каждого выбранного столбца. Для последовательности 1, 2, 1, 1, 3, 3, 1, 1, 3, 3 частоты равны 5, 1, 4, проценты — 50, 10, 40, накопленные проценты — 50, 60, 100. Пропуски подсчитываются отдельно. STORE записывает категории и выбранные статистики в порядке подкоманд. [Формулы и числовой пример Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/tables/how-to/tally-individual-variables/methods-and-formulas/methods-and-formulas/). [Руководство по командам, раздел TALLY](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf).

На официальном листе ChocolatePreferences.MWX (400 ответов, SHA-256 `5c47ef8d0cba5e29210239b33cdf697934c45b58b02ed34d53315380eaea937d`) расчёт Craft воспроизвёл все 12 опубликованных чисел. После сохранения и повторного открытия в Craft таблицы в проектах SigmaTab и MPX совпали с исходным расчётом. [Пример Minitab и исходный лист](https://support.minitab.com/en-us/minitab/help-and-how-to/statistics/tables/how-to/tally-individual-variables/before-you-start/example/).

### Статистика столбца

В опубликованном примере Minitab столбец содержит 6, 3 и 15. Craft получил среднее 8, медиану 6, размах 12, сумму 24 и сумму квадратов 270. Выборочное стандартное отклонение равно 6,245 при округлении до трёх знаков. При повторном открытии в Craft проектов SIGMATAB и MPX восстановились все 11 выбранных показателей и 11 констант листа. [Примеры формул Minitab](https://support.minitab.com/en-us/minitab-solution-center/data-prep/calculated-columns/equation-syntax-and-functions/).

### Построчная статистика

Команда `RSUM C2-C4 'Sum'` воспроизвела 143, 155 и 110 забракованных деталей для трёх станков из примера Minitab. После сохранения и открытия листа в Craft через SIGMATAB и MPX суммы сохранились. Изменение первой смены с 48 до 49 пересчитало назначенную формулу среднего по сменам до 48 в обоих проектах. [Исходные значения и ожидаемые суммы](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/column-statistics-and-row-statistics/overview/).

### Формулы PERC, GMEAN и NSCORES

Первый квартиль выборки 2, 3, 5, 7 равен 2,25 при интерполяции по позиции p(N+1). Геометрическое среднее 6, 3, 15 равно 6,4633040701. Назначенные формулы восстановились после сохранения и открытия в Craft через SIGMATAB и MPX. При замене 2 на 1 первый квартиль пересчитался до 1,5. [Процентиль в Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/statistics-calculator-functions/percentile-function/) · [Геометрическое среднее в Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/statistics-calculator-functions/geometric-mean-function/).

В таблице Example на странице Normal scores function девять из десяти оценок совпали с Craft до пяти десятичных знаков. Для 0,2 (ранг 2, N=10) таблица указывает −0,65542. По формуле руководства Φ⁻¹((2−0,375)/(10+0,25)) получается −1,00049. Craft применяет опубликованную формулу, а при совпадениях использует средний ранг. [Пример с десятью наблюдениями](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/statistics-calculator-functions/normal-scores-function/) · [Session Commands, раздел NSCORES](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf).

### Стандартизация столбцов

На исходном листе ParticleBoard.MWX команда `CENTER 'Density' 'Temp', 'Std Density' 'Std Temp'.` добавила стандартизованные плотность и температуру. Все шесть значений, опубликованных Minitab, совпали после округления до пяти десятичных знаков. В первой строке Craft получил −0,99293 для плотности и 0,95796 для температуры. [Пример Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/standardize/example/) · Результат в MPX (`20261125-analysis-components/center-columns/ParticleBoard-Standardized.mpx`)

На отдельном листе с пропуском проверены стандартная шкала и линейное преобразование к диапазону от 0 до 100. Craft записал оба результата в SIGMATAB и MPX и прочитал их обратно. Журнал (`20261125-analysis-components/center-columns/roundtrip.log`)

### Тригонометрические формулы калькулятора

На контрольном листе Craft вычислил RADIANS(45) = 0,7853981633974483 и ATAN(25) = 1,5308176396716067. Оба значения совпадают с примерами Minitab до двенадцатого десятичного знака. В MPX выражения RADIANS, DEGREES(ACOS) и ATAN записаны в FormulaManager внутри /sheets/0/sheet.json. После открытия SIGMATAB и MPX в Craft изменение исходного угла с 45° на 180° пересчитало результат в π. [RADIANS в Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/trigonometry-calculator-functions/radians-function/) · [ATAN в Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/trigonometry-calculator-functions/arctangent-function/) · Проверка сохранённых проектов (`20261125-analysis-components/calculator-trigonometry/roundtrip.log`)

Во вводном абзаце справки Minitab по ACOS для аргумента 0,5 указано π/6. Математически arccos(0,5) = π/3. Craft возвращает π/3, что при переводе в градусы даёт 60°. Для аргумента 0 результат Craft согласуется с таблицей Example на той же странице. [Справка ACOS](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/trigonometry-calculator-functions/arccosine-function/)

### Преобразования Фримена — Тьюки

Калькулятор воспроизвёл пять значений для счётных данных (FTC) и шесть значений для долей (FTP) из справки Minitab с точностью до пяти десятичных знаков. После открытия MPX и SIGMATAB в Craft изменение числа распознанных слов с 24 до 80 при 160 испытаниях пересчитало результат с 0,40072 до π/4. [Пример FTC](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/arithmetic-calculator-functions/transform-count-function/) · [Пример FTP](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/arithmetic-calculator-functions/transform-proportion-function/) · Контрольный проект MPX (`20261125-analysis-components/freeman-tukey/Freeman-Tukey.mpx`) · Журнал (`20261125-analysis-components/freeman-tukey/roundtrip.log`)

### Гамма-функции калькулятора

Формула в справке Minitab задаёт IGAMMA(x,a) как интеграл от 0 до x без деления на Γ(a). Контрольный пример IGAMMA(1,2) сам по себе не различает два определения, поскольку Γ(2) = 1. Поэтому в Craft дополнительно проверено значение IGAMMA(2,3) = 2 − 10 exp(−2) ≈ 0,6466471676. [Формула Minitab](https://support.minitab.com/en-us/minitab/png/gamma_incomplete_gamma_lngamma_functions.dita_dctm_Chron0900045780150c87_3.png)

Результаты трёх примеров после округления совпали со справкой Minitab. После повторного открытия SIGMATAB и MPX в Craft изменение предела и формы пересчитало интеграл. [Примеры Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/calculations-data-generation-and-matrices/calculator/calculator-functions/arithmetic-calculator-functions/gamma-incomplete-gamma-and-natural-log-of-gamma-functions/) · Проект MPX (`20261125-analysis-components/calculator-gamma/Gamma.mpx`) · Журнал проверки (`20261125-analysis-components/calculator-gamma/roundtrip.log`)

### Нормальное распределение

В примере по розливу бутылок средний вес равен 12 унциям, стандартное отклонение — 0,25 унции. Для 11,5 и 12,5 унции команда CDF дала 0,02275013 и 0,97724987. В примере по сроку службы нагревателей при среднем 1000 ч и отклонении 300 ч пятый и девяносто пятый процентили составили 506,544 и 1493,456 ч. Контрольный проект содержит исходные значения, вычисленные столбцы и таблицу отчёта. Оба формата повторно открыты в Craft с проверкой чисел в столбцах и отчёте. [Пример CDF](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/how-to/probability-distributions/before-you-start/example-of-cumulative-distribution-function-cdf/) · [Пример INVCDF](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/how-to/probability-distributions/before-you-start/example-of-inverse-cumulative-distribution-function-icdf/) · Проект MPX (`20261125-analysis-components/normal-distribution/Normal.mpx`)

### Непрерывное равномерное распределение

В справке Minitab приведён диапазон длины деталей от 0,5 до 0,6 см. Для этого интервала аналитически получены контрольные значения: плотность 10 см⁻¹ внутри интервала, накопленная вероятность 0,5 при длине 0,55 см и квантиль 0,595 см при вероятности 0,95. В Craft эти значения получены через PDF, CDF и INVCDF с подкомандой UNIFORM. После повторного открытия MPX и SIGMATAB сохранены три столбца и таблица отчёта. [Пример интервала Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/supporting-topics/distributions/uniform-distribution/) · Контрольный проект (`20261125-analysis-components/uniform-distribution/Part-lengths.mpx`) · Сверка (`20261125-analysis-components/uniform-distribution/roundtrip.log`)

### Экспоненциальное распределение

В примере Minitab порог 5 часов означает, что до этого времени вероятность отказа равна нулю. Для контрольного листа выбран масштаб 2 часа. При 7 часах накопленная вероятность равна 1 − exp(−1) ≈ 0,63212056, плотность — exp(−1)/2 ≈ 0,18393972 ч⁻¹. Для вероятности 0,95 квантиль равен 5 − 2 ln(0,05) ≈ 10,99146455 ч. При вероятности 1 конечного квантиля нет. Все три столбца и таблица отчёта повторно прочитаны в Craft из MPX и SIGMATAB. [Описание параметров Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/supporting-topics/distributions/exponential-distribution/) · Проект MPX (`20261125-analysis-components/exponential-distribution/Component-lifetime.mpx`) · Результаты проверки (`20261125-analysis-components/exponential-distribution/roundtrip.log`)

### Логистическое распределение и распределение Лапласа

Команды PDF, CDF и INVCDF принимают подкоманды LOGISTIC и LAPLACE с положением и масштабом. При положении 10 и масштабе 2 обе медианы равны 10. Нижний квартиль логистического распределения равен 10 − 2 ln(3) ≈ 7,80277542, нижний квартиль распределения Лапласа — 10 − 2 ln(2) ≈ 8,61370564. Для x = 8 накопленные вероятности равны 0,26894142 и 0,18393972 соответственно. Значения получены из аналитических формул. При повторном открытии MPX и SIGMATAB в Craft проверены шесть расчётных столбцов и таблицы обоих отчётов. [Определения Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/probability-distribution-plot/methods-and-formulas/methods-and-formulas/) · Контрольный проект (`20261125-analysis-components/logistic-laplace/Location-scale.mpx`) · Журнал (`20261125-analysis-components/logistic-laplace/roundtrip.log`)

### Распределения экстремальных значений

Для максимума (LEXTREME) и минимума (SEXTREME) доступны команды PDF, CDF и INVCDF. Контрольный лист использует положение 10 и масштаб 2. При x = 10 вероятности равны exp(−1) ≈ 0,36787944 для максимума и 1 − exp(−1) ≈ 0,63212056 для минимума. Медианы равны 10,73302584 и 9,26697416 соответственно. Это аналитические контрольные значения. После открытия MPX и SIGMATAB в Craft проверены шесть столбцов и таблицы обоих отчётов. [Описание Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/supporting-topics/distributions/smallest-and-largest-extreme-value-distributions/) · Контрольный проект (`20261125-analysis-components/extreme-value-distributions/Extreme-values.mpx`) · Журнал (`20261125-analysis-components/extreme-value-distributions/roundtrip.log`)

### Распределение Коши

Подкоманда CAUCHY задаёт положение и масштаб для PDF, CDF и INVCDF. При положении 10 и масштабе 2 квартили равны 8, 10 и 12, а плотность в точке 10 равна 1/(2π) ≈ 0,1591549431. Числа рассчитаны аналитически. Дополнительно проверен левый хвост стандартного распределения при x = −10²⁰, для которого вероятность около 3,1831 × 10⁻²¹ сохраняется при обратном расчёте. При повторном открытии в Craft из MPX и SIGMATAB прочитаны три столбца и таблица отчёта. [Параметры Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/how-to/probability-distributions/perform-the-analysis/select-the-distribution-and-enter-the-parameters/) · Проект MPX (`20261125-analysis-components/cauchy-distribution/Cauchy.mpx`) · Журнал (`20261125-analysis-components/cauchy-distribution/roundtrip.log`)

### Логнормальное и логлогистическое распределения

Команды PDF, CDF и INVCDF принимают LNORMAL и LLOGISTIC с положением и масштабом в логарифмической шкале и необязательным порогом в исходной шкале. В контрольном проекте положение равно ln(2), масштаб — 0,5, порог — 5. Обе медианы равны 7. Верхний квартиль логнормального распределения равен 7,80216422, логлогистического — 8,46410162. Эти значения рассчитаны аналитически. После открытия MPX и SIGMATAB в Craft проверены шесть столбцов и обе таблицы отчёта. [Определение параметров Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/graphs/probability-distribution-plot/create-the-graph/select-the-distribution-and-parameters/) · Контрольный проект (`20261125-analysis-components/log-probability-distributions/Shifted-durations.mpx`) · Журнал проверки (`20261125-analysis-components/log-probability-distributions/roundtrip.log`)

### Распределение Вейбулла в калькуляторе вероятностей

В меню «Вычисления → Распределения вероятностей → Распределение Вейбулла» задаются форма, масштаб и необязательный порог. Для примера со временем отказа выполните команду `CDF C1 C3; WEIBULL 2 3 5.` с подкомандой на новой строке. При времени 4, 5 и 8 накопленные вероятности равны 0, 0 и 0,6321205588. Значение 8 равно сумме порога 5 и масштаба 3, поэтому вероятность в этой точке равна 1 − exp(−1). Обратный расчёт при вероятности 0,5 даёт 7,4976638335. Входной лист (`20261125-analysis-components/weibull-probability-distribution/Failure-time.csv`) · [Параметры и интерпретация масштаба в Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/supporting-topics/distributions/weibull-distribution/)

### Гамма-распределение в калькуляторе вероятностей

В меню «Вычисления → Распределения вероятностей → Гамма-распределение» укажите форму, масштаб и порог. Для формы 2, масштаба 3 и порога 5 накопленная вероятность при времени 8 равна 1 − 2/e (0,2642411177), плотность равна 1/(3e) (0,1226264804), а медиана равна 10,0350409700. Команды PDF, CDF и INVCDF принимают те же параметры через подкоманду GAMMA. Контрольный лист (`20261125-analysis-components/gamma-probability-distribution/Waiting-time.csv`) · [Параметры в Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/how-to/probability-distributions/perform-the-analysis/select-the-distribution-and-enter-the-parameters/)

### Бета-распределение в калькуляторе вероятностей

В меню «Вычисления → Распределения вероятностей → Бета-распределение» задаются два положительных параметра формы. В примере из справки Minitab они равны 3 и 2. Для этих параметров плотность равна 12x²(1−x), а накопленная вероятность равна 4x³−3x⁴ при 0 ≤ x ≤ 1. В точке 0,5 контрольные значения составляют 1,5 и 0,3125 соответственно. Обратный расчёт при вероятности 0,3125 возвращает 0,5. Контрольный проект (`20261125-analysis-components/beta-probability-distribution/Fractions.mpx`) · [Пример Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/how-to/probability-distributions/perform-the-analysis/select-the-distribution-and-enter-the-parameters/)

### Треугольное распределение в калькуляторе вероятностей

Подкоманда TRIANGULAR принимает три числа в порядке «нижняя граница, мода, верхняя граница». Тот же порядок полей использует диалог «Вычисления → Распределения вероятностей → Треугольное». Для параметров 10, 50 и 100 накопленная вероятность в точке 75 равна 1 − (100−75)² / ((100−10)(100−50)) = 31/36. Плотность в этой точке равна 1/90. Контрольный проект (`20261125-analysis-components/triangular-probability-distribution/Duration.mpx`) · [Справочник команд Minitab](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf)

### Биномиальное распределение в калькуляторе вероятностей

В примере Minitab с пятью испытаниями и вероятностью события 0,4 накопленная вероятность для одного события равна 0,33696, для двух — 0,68256. Для запрошенной вероятности 0,5 отчёт INVCDF показывает обе строки, а в столбец записывает 2. В меню «Вычисления → Распределения вероятностей → Биномиальное» доступны вероятность ровно x событий, накопленная вероятность и обратный расчёт. Контрольный проект (`20261125-analysis-components/binomial-probability-distribution/Trials.mpx`) · [Пример дискретного квантиля Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/supporting-topics/data/why-the-icdf-may-not-exist/)

### Распределение Пуассона в калькуляторе вероятностей

Команды PDF, CDF и INVCDF принимают подкоманду POISSON с одним параметром — средним числом событий. Для примера Minitab со средним числом жалоб 10 в день вероятность ровно 5, 10 и 15 жалоб составляет соответственно 0,037833, 0,125110 и 0,034718 при округлении до шести знаков. При запросе медианы отчёт показывает накопленные вероятности для 9 и 10 жалоб, а в столбец записывается 10. Контрольный проект (`20261125-analysis-components/poisson-probability-distribution/Complaints.mpx`) · [Пример Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/supporting-topics/basics/continuous-and-discrete-probability-distributions/)

### Выборка без возвращения и дискретное равномерное распределение

В меню «Вычисления → Распределения вероятностей» гипергеометрическое распределение принимает размер совокупности, число событий в ней и размер выборки. Подкоманда HYPERGEOMETRIC использует тот же порядок. Если выбрать 2 детали из 10, среди которых 3 дефектные, возможны 45 равновероятных пар. Из них 21 содержит ровно одну дефектную деталь, а 42 содержат не более одной. Подкоманда INTEGER принимает включительные целые границы. Для кубика от 1 до 6 наименьшее значение с накопленной вероятностью не менее 0,5 равно 3. Контрольный проект (`20261125-analysis-components/finite-discrete-probabilities/Selection.mpx`) · [Справочник команд Minitab](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf)

### Число испытаний до заданного события

В калькуляторе вероятностей GEOMETRIC принимает вероятность события, NEGBINOMIAL также принимает требуемое число событий. В диалоге можно выбрать все испытания (TOTAL) или только неудачи (NONEVENT). В Craft при отсутствии уточняющей подкоманды выбран TOTAL. При вероятности события 0,5 шанс получить второе событие за три испытания равен 0,5, за четыре — 0,6875. Поэтому квантиль уровня 0,6 равен четырём испытаниям или двум неудачам. Контрольный проект (`20261125-analysis-components/waiting-trial-distributions/Trials.mpx`) · [Режимы подсчёта Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/minitab-environment/settings-and-defaults/individual-commands/distributions/)

### Дискретное распределение из двух столбцов

Команды PDF, CDF и INVCDF принимают подкоманду DISCRETE со столбцами значений и вероятностей. Для таблицы из справки Minitab вероятность значения 2 равна 0,70, накопленная вероятность в этой точке — 0,86, медиана — 2. В отчёте о медиане Craft показывает соседние значения 1 и 2. Контрольный проект (`20261125-analysis-components/table-probability-distribution/Counts.mpx`) · [Исходная таблица Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/probability-distributions-random-data-and-resampling-analyses/how-to/probability-distributions/perform-the-analysis/select-the-distribution-and-enter-the-parameters/)

### Распределение χ² в калькуляторе вероятностей

CHISQUARE принимает число степеней свободы, а для CDF и INVCDF — также необязательный параметр нецентральности λ. При одной степени свободы и λ = 4 случайная величина имеет вид (Z + 2)² для стандартного нормального Z. Поэтому вероятность значения не выше 4 равна Φ(0) − Φ(−4) = 0,4999683287581669. Этот эталон и обратный расчёт проверены в Craft. Контрольный проект (`20261125-analysis-components/chi-square-probability-distribution/Chi-square.mpx`) · [Справочник команд Minitab](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf)

### Распределение Фишера в калькуляторе вероятностей

Подкоманда F принимает степени свободы числителя и знаменателя. Для CDF и INVCDF можно также задать нецентральность λ. При обеих степенях свободы, равных 2, накопленная вероятность выражается как z·exp(−λ(1−z)/2), где z = x/(1+x). Поэтому при x = 1 и λ = 4 результат равен 1/(2e), а центральная плотность в той же точке равна 1/4. Контрольный проект (`20261125-analysis-components/fisher-probability-distribution/Ratios.mpx`) · [Справочник команд Minitab](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf)

### Распределение Стьюдента в калькуляторе вероятностей

Подкоманда T принимает число степеней свободы. Для CDF и INVCDF можно указать положительную или отрицательную нецентральность δ. Для проверки при двух степенях свободы и δ = 1 использовано представление T = (Z + 1)/√(V/2), где Z стандартно нормально, а V независимо и имеет распределение χ² с двумя степенями свободы. Тогда CDF(1) = Φ(−1) + exp(−1/3)·Φ(1/√3)/√3. Для δ = −1 значение CDF(−1) дополняет эту вероятность до единицы. Контрольный проект (`20261125-analysis-components/student-probability-distribution/Student.mpx`) · [Определение нецентрального t](https://docs.scipy.org/doc/scipy/reference/generated/scipy.stats.nct.html) · [Справочник команд Minitab](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf)

### Таблица распределения без входного столбца

В окне команд введите `PDF;` и на следующей строке `INTEGER 1 6.` — в навигаторе появится таблица с шестью исходами и вероятностью 1/6 для каждого. Команды PDF и CDF допускают такой запуск для семи дискретных распределений. Для DISCRETE строками отчёта служат значения из заданного пользователем столбца. Для бесконечного распределения Craft указывает в заголовке диапазон квантилей 0,00005…0,99995. Для среднего Пуассона 1 это значения от 0 до 7 включительно. Проект с тремя отчётами (`20261125-analysis-components/discrete-distribution-tables/Probability-tables.mpx`) · [Справочник команд Minitab, PDF и CDF](https://support.minitab.com/en-us/minitab/media/pdfs/notranslate/session_commands.pdf)

### Соединение текстовых столбцов

В меню «Данные → Соединить текстовые столбцы…» выберите столбцы в нужном порядке и укажите, куда сохранить результат. Например, для столбцов Part и Size команда `CONCATENATE C1 C2 C3.` соединяет P6501 и S в P6501S. Разделители берутся из исходного текста. Текстовые столбцы можно также перечислить диапазоном. Исходный лист (`20261125-analysis-components/worksheet-concatenate/Parts.csv`) · [Пример Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/how-to/concatenate-text-values/example/)

После открытия экспортированных MWX и MPX через SigmaCore сверены имена и значения трёх столбцов. Текстовый столбец «Item and size» содержит P6501S, P6501M, P6502M и P6502L. В истории открытого MPX сохранилась команда CONCATENATE с именем столбца назначения. Лист MWX (`20261125-analysis-components/worksheet-concatenate/Parts-and-sizes.mwx`) · Проект MPX (`20261125-analysis-components/worksheet-concatenate/Parts-and-sizes.mpx`) · Результаты сверки (`20261125-analysis-components/worksheet-concatenate/export.log`)

Команда `TEXT C1 C1.` преобразует числовые артикулы в текст на месте. После этого `CONCATENATE` воспроизводит четыре значения из примера Minitab: 6501S, 6501M, 6502M, 6502L. При повторном чтении MWX и MPX в SigmaCore сверены тип исходного столбца, данные и названия. MPX также сохраняет обе команды в истории. Для числовых значений реализованы DECIMALS, SIGNIFICANT и MISSING. Параметры ширины текста WIDTH и MAXWIDTH пока недоступны. Команды примера (`20261125-analysis-components/worksheet-text/Parts.mtb`) · Проект MPX (`20261125-analysis-components/worksheet-text/Parts-and-sizes.mpx`)


### Извлечение компонентов даты в текст

В меню «Данные → Дата и время → Извлечь в текст…» выберите квартал и год. Для восьми месяцев с августа 2014 по март 2015 результат из примера Minitab содержит две строки Q32014, три строки Q42014 и три строки Q12015. Поддерживаются двузначный и четырёхзначный год, календарные компоненты и доли секунды до тысячных. Дни недели и месяцы используют английские сокращения из справочника команд. Для недели применяется стандартное правило Minitab с началом второй недели в первое воскресенье после 1 января. Исходный лист (`20261125-analysis-components/date-extract-text/Months.mwx`) · Проект с результатом (`20261125-analysis-components/date-extract-text/Quarters.mpx`) · [Пример Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/how-to/round-or-extract-date-time-components/example-of-extracting-date-components/)

### Извлечение компонентов даты в числа

В меню «Данные → Дата и время → Извлечь в числа…» выберите неделю. В опубликованном примере Minitab датам 30 и 31 января, 4 апреля и 30 июня 2015 года соответствуют недели 5, 5, 14 и 27. Команда `NUMERIC C1 'Week'; WEEK.` сохраняет эти значения в числовой столбец. Без подкоманд NUMERIC возвращает серийное значение даты и времени. Исходный лист (`20261125-analysis-components/date-extract-numeric/Sales.mwx`) · Проект с номерами недель (`20261125-analysis-components/date-extract-numeric/Weeks.mpx`) · [Данные Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/how-to/round-or-extract-date-time-components/overview/)

### Сохранение исходного формата даты

В листе AirPassengers.MWX на 108 строк Minitab хранит формат даты в трёх полях. Поле TimeFmt17_DEP в этом файле отличается от TimeFmt14_DEP и по содержимому, и по длине. Craft SigmaTab сохраняет исходные поля при открытии листа, сохранении в SIGMATAB и дальнейшем экспорте в MWX и MPX. После изменения типа столбца или режима отображения даты экспорт использует формат нового типа. Для AirPassengers независимо сверены значения всех трёх полей в исходном и обоих экспортированных архивах. Сверка полей (`20261125-analysis-components/imported-date-format/format.log`) · Проект MPX (`20261125-analysis-components/imported-date-format/AirPassengers.mpx`)

При открытии AirPassengers.MWX в таблице показаны год и месяц, начиная с 2010-02 и 2010-03. В исходном поле TimeFmt первые два компонента имеют коды 1 и 4, ширину 4 и 2 и разделитель «-». Редактор ячейки показывает полную дату, чтобы сохранить день при правке. Исходный лист (`20261125-analysis-components/arima/AirPassengers.MWX`)

### Округление даты и времени

«Данные → Дата и время → Округлить дату и время…» записывает результат в столбец типа дата/время. Команда DROUND поддерживает округление вниз, вверх и до ближайшей границы, с единицами от года до тысячной секунды. Для ближайшего месяца граница проходит в начале 16-го числа, для квартала — 16-го числа среднего месяца, для года — 1 июля. В проверочном листе четыре исходных времени продаж после округления вниз до дня соответствуют полуночи. [Пример Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/how-to/round-or-extract-date-time-components/overview/) · [Правила округления](https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/how-to/round-or-extract-date-time-components/round-date-time-data/) · Проект с результатом (`20261125-analysis-components/date-rounding/Days.mpx`)

### Удаление переменных листа

В меню «Данные → Удалить переменные…» можно выбрать столбцы, константы и матрицы активного листа. В контрольном проекте команда `ERASE C1 K1 M1.` удаляет временный столбец, константу и матрицу. При повторном открытии MPX остаётся C2 «Measurement» со значениями 125 и 130. Если на переменную ссылается формула, которая должна остаться, Craft отклоняет всю команду. В Craft операция доступна в общей истории отмены изменений листа. Руководство Minitab описывает Erase Variables как необратимую операцию. [Руководство Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/how-to/using-worksheets/work-with-data-in-cells-rows-and-columns/) · Исходный проект (`20261125-analysis-components/erase-variables/Before.mpx`) · Результат (`20261125-analysis-components/erase-variables/After.mpx`)

### Сведения о рабочем листе

В командной строке `INFO.` выводит столбцы с их именами, числом строк и пропусков, формулами и режимом пересчёта. Для текстового столбца слева выводится T. Отдельные таблицы содержат сохранённые константы и размеры матриц. Команда `INFO 'Label' C1.` ограничивает вывод двумя столбцами в указанном порядке. В контрольном листе C1 содержит значения 1, пропуск и 3. После экспорта и открытия MPX в Craft сохранились обе сводки, число пропусков и история команд. Описание INFO в справочнике Minitab (`20261125-analysis-components/minitab-session-commands.txt:6417`) · Контрольный проект (`20261125-analysis-components/worksheet-info/Worksheet-info.mpx`)

### Исходные столбцы отчётов после повторного экспорта MPX

Проект Reports.MPX из Minitab 22.6 содержит гистограмму Days и описательную статистику Days. В метаданных первого отчёта указаны два исходных столбца, у второго — три. После открытия в Craft, сохранения в SIGMATAB и экспорта в MPX у обоих отчётов сверены идентификаторы листов и столбцов, порядок зависимостей и полные записи строк команд. В частности, сохранились позиции C4 в `Describe C4` и C1, C5 в `By C1 C5`. Экспортированная копия открыта в Craft. Исходный Reports.MPX (`Windows-22.6.0.0/Reports.MPX`) · Копия после экспорта (`20261125-analysis-components/worksheet-info/Reexported-Reports.mpx`)

Для полностью прочитанной табличной команды с одной группой вывода Craft также сохраняет исходные файлы команды в проекте SIGMATAB. В Reports.MPX совпали данные обеих записей команд, включая время выполнения и ParsedCommand, а также байты всех шести файлов результатов. Документ группы описательной статистики сохранил исходные 51 392 байта. Проект после повторного экспорта (`20261125-analysis-components/worksheet-info/Reports-preserved.mpx`)

### Инструкции Minitab Assistant в результатах проекта

В проекте Assistant_PlackettBurman.MPX группа Create Screening Design содержит текст из пяти шагов. В третьем шаге Minitab указывает столбец C14 для отклика, в пятом предлагает выбрать до пяти факторов для дальнейшего моделирования. Craft выводит исходный текст в карточке результата. При открытии ранее сохранённого проекта SIGMATAB текст восстанавливается из архивной группы. После повторного экспорта документ группы совпал с оригиналом побайтно (4 160 байт). Исходный проект (`20261125-analysis-components/plackett-burman-analysis/Assistant_PlackettBurman.MPX`) · Экспортированная копия (`20261125-analysis-components/plackett-burman-analysis/Assistant-with-instructions.mpx`)

В этой группе видимый элемент класса 1367 с назначением `FITSCREENINGMODEL` соответствует действию «Fit the screening model». В Craft ему соответствует кнопка «Подобрать модель отсеивающего плана…». Кнопка выбирает исходный лист и открывает параметры анализа его плана. Для отклика C14 в контрольном проекте проверены 12 расчётных значений, две остаточные степени свободы и остаточное стандартное отклонение 2,551145. Значения для сравнения (`20261125-analysis-components/plackett-burman-analysis/reference.json`) · Проект с действием Assistant (`20261125-analysis-components/plackett-burman-analysis/Assistant-screening-action.mpx`)

В исходной группе рядом с подбором модели записана ссылка `PRE_EXPERIMENT_CHECKLIST.HTML`. Craft открывает по ней локальную памятку с четырьмя раскрывающимися разделами. На опубликованном экране Minitab эти разделы посвящены подготовке участников, проверке измерительной системы, проверке сочетаний факторов и пробным опытам. В Craft даны собственные пояснения на русском языке. [Пример Minitab](https://blog.minitab.com/en/blog/statistics-and-quality-improvement/create-a-doe-screening-experiment-with-the-assistant-in-minitab-17) · Исходный экран памятки (`20261125-analysis-components/plackett-burman-analysis/minitab-checklist-source.png`)

Команда `PRINT` класса 1367 в отчёте Assistant открывает диалог печати бланка сбора данных. Бланк Craft показывает номер опыта, уровни факторов и пустую строку для отклика. В проекте Плакетта–Бермана все 12 опытов с девятью факторами помещаются на одной альбомной странице A4. Сверены значения всех строк PDF с рабочим листом. На копии с двумя блоками и обратным порядком строк проверены отдельные страницы блоков и сортировка по RunOrder. Пример Minitab (`20261125-analysis-components/plackett-burman-analysis/minitab-form-source.png`) · Бланк Craft (`20261125-analysis-components/plackett-burman-analysis/Бланк сбора данных.pdf`)

Графический документ Summary Report в Assistant_PlackettBurman.MPX содержит в Graph.FigureList три табличных элемента. Craft читает описание плана, заголовок Factors and Settings и таблицу из девяти факторов с уровнями Low и High. Для отклика Fat Removed в плане 12 опытов. Уровни ExtPr составляют 30 и 50, а уровни Type — Ridged и Flat. Проверены все девять строк, восстановление из ранее сохранённого SIGMATAB и сохранение исходных байтов документа графика при повторном экспорте MPX. Таблицы отчёта в PDF (`20261125-analysis-components/plackett-burman-analysis/Сводный отчёт.pdf`) · Проект после экспорта (`20261125-analysis-components/plackett-burman-analysis/Assistant-summary-report.mpx`)

В Summary Report для 12 опытов тип графика 71 содержит шкалу мощности в DataRepState. Для засечек 60% и 80% поле DivisionBottomLabels задаёт сдвиг среднего 1,69 и 2,30 стандартного отклонения. В примечании Minitab приведён порог 1,07 для 24 опытов, а в подсказке — уровень значимости 0,10. Craft отображает сохранённые значения. Они восстановлены из исходного MPX и ранее сохранённого SIGMATAB. После экспорта документ графика совпал с оригиналом побайтно. Шкала в PDF (`20261125-analysis-components/plackett-burman-analysis/Обнаружение эффекта.pdf`) · Проект после экспорта (`20261125-analysis-components/plackett-burman-analysis/Assistant-detection-scale.mpx`)

В Report Card проекта Assistant_PlackettBurman.MPX три столбца — Check, Status и Description. Craft читает исходные названия Randomization и Next Steps, оба значка с кодом 4 и пять шагов, включая ввод отклика в C14. Информационный значок соответствует [опубликованной карточке Minitab](https://blog.minitab.com/en/blog/statistics-and-quality-improvement/create-a-doe-screening-experiment-with-the-assistant-in-minitab-17). При повторном открытии ранее сохранённого проекта Craft и экспортированной копии MPX карточки совпали. В копии все 181 955 байт документа графика совпали с оригиналом. Карточка Craft в PDF (`20261125-analysis-components/plackett-burman-analysis/Карточка эксперимента.pdf`) · Копия MPX (`20261125-analysis-components/plackett-burman-analysis/Assistant-report-card.mpx`).

В Sales_CatchUp четыре графика Time Series Plot of Sales ссылаются на общий сохранённый столбец Sales в фигуре 17. Каждый график выбирает собственные 24 строки битовой маской GraphModels[0].Rows. Если брать весь столбец для каждой фигуры, все четыре графика ошибочно покажут один и тот же ряд. Маски фигур 17–20 дают соответственно Anne, David, Jane и Jose. Вместе они покрывают каждую из 96 строк листа Quotas ровно один раз. Для первого месяца продажи равны 6162, 5637, 6773 и 6891. Сохранённые значения графиков сверены с листом, месяц и продавец взяты из соответствующей строки. Это эталон данных для импорта. Все 96 точек с номером исходной строки (`20261125-analysis-components/mpx-native-plots/Sales_CatchUp-time-series.csv`).

Craft отображает четыре сохранённых временных ряда Sales_CatchUp. При открытии MPX, восстановлении прежней версии предпросмотра в проекте Craft и повторном открытии экспортированной копии совпали графики, подзаголовки и значения всех 96 наблюдений. Нативные графики Craft в PDF (`20261125-analysis-components/mpx-native-plots/Sales_CatchUp-time-series.pdf`).

Для фигур 17–20 из команды 16 проекта Sales_CatchUp сохранены одинаковые границы области построения. В Panels[0].Frame у XScale.CalcScale границы равны −1,375 и 98,375, у YScale.CalcScale — 4825 и 14888. Craft размещает каждую точку по координате XCol соответствующей строки исходной таблицы. Например, первый месяц Anne имеет координату 3, а David — 1. Подписи по горизонтали используют StampIndices из проекта (1, 10, 20, …, 90) и даты общего столбца Month. На листе Quotas и в сохранённой таблице графика поле TimeFmt имеет значение [1140932706, 0, 0, 0, 3801120]. В нём два поля шириной четыре, разделённые пробелом. Craft выводит полное английское название месяца и год, например January 2018. Такой вид компонентов mmmm и yyyy описан в [справке Minitab](https://support.minitab.com/en-us/minitab/help-and-how-to/manipulate-data-in-worksheets-columns-and-rows/supporting-topics/date-time-data-and-formats/defining-custom-date-time-display-formats/). Проверены границы обеих осей, координаты всех 96 точек и восстановление графиков после экспорта в MPX.


В исходном Sales_CatchUp.MPX график команды 16 хранит STAMP в CmndsToGraphsheets[1].Key.MiniCmnd.SubCmnds. У STAMP класс 10, а каждый InputArgs с ArgType 3 ссылается на столбец сохранённого снимка. Craft записывает эти ссылки в порядке выбора столбцов и сохраняет CONNECT или SYMBOL при выборе только линий или только точек. В примере StockPrice из двух документов графиков извлечены команды с двумя и тремя столбцами меток. Повторное выполнение на листе экспортированного проекта в Craft воспроизвело оба исходных результата. Проект MPX (`20261125-analysis-components/time-series-plot/StockPrice-graph-commands.mpx`) · Извлечённые команды (`20261125-analysis-components/time-series-plot/StockPrice-graph-commands.mtb`).
