# Выпуск Craft SigmaTab для macOS

Для каждой новой версии при подготовке сборки составь метаданные для zerotoone.ru. Без них сайт пропустит релиз. Правило действует и при редактировании уже опубликованного описания на GitHub.

- [ ] Сверь полную версию с CraftSigmaTabReleaseVersion, базовую версию с CFBundleShortVersionString и номер сборки с CFBundleVersion в Contents/Info.plist приложения внутри итогового DMG. Проверь требования к системе, архитектуру и подпись.
- [ ] В конец исходного описания GitHub Release в asyakovenko/craft-sigmatab добавь ровно один HTML-комментарий в одну строку без Markdown-ограждения. При правке обнови его на месте. Пример для alpha.15, значения замени по фактической сборке.

```html
<!-- sigmatab-release {"build":17,"macos":"14","architecture":"arm64","signing":"unsigned","changes":["Расширены настройки графиков ECDF и Marginal Plot."]} -->
```

- [ ] Проверь JSON. build — положительное целое число, changes — от 1 до 4 непустых строк на русском, каждая до 1000 байт UTF-8. Для локальной подписи ad hoc укажи unsigned, для подтверждённой нотариальной проверки Apple — notarized. Сейчас сайт принимает только macos «14» и architecture «arm64». Если сборка выходит за рамки формата, сначала согласуй обновление обработчика сайта.
- [ ] Для версии V вида X.Y.Z-beta.N или X.Y.Z-alpha.N используй тег vV и файл Craft-SigmaTab-V-macos-arm64.dmg. Пример для беты — v1.0.0-beta.1 и Craft-SigmaTab-1.0.0-beta.1-macos-arm64.dmg. После публикации проверь через GitHub API исходное поле body, дату публикации, draft=false, ровно один подходящий DMG в состоянии uploaded, размер до 512 МиБ и совпадение digest SHA-256 с локальным файлом.
- [ ] После очередной синхронизации (интервал 15 минут) проверь версию, сборку и изменения на https://zerotoone.ru/software/download/ и SHA-256 файла по https://zerotoone.ru/software/download/macos/. До совпадения не отмечай обновление сайта завершённым.
