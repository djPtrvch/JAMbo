# JAMbo для iPad — Swift-версия (Swift Playgrounds)

Нативное приложение ios/JAMbo.swiftpm, стабильная ветка swift. Правила работы и выдачи — [AGENTS.md в swift](https://github.com/djPtrvch/JAMbo/blob/swift/AGENTS.md). Веб и вехи — исторический справочник, не источник для автоматического возврата старого поведения.

## Структура
- `JAMbo.swiftpm/Core/` — DSP и модель, только Foundation и Synchronization (Accelerate — только под `#if canImport(Accelerate)` с обычной реализацией рядом). Util/ (атомарные значения, очереди, CPU), Engine/ (AudioCore — весь звук), Model/ (Params, Project, правки, UNDO), Sequencer/, Sampler/, Synth/, Jambo/, FX/, Mod/, Master/, EQ/, Icons/.
- `JAMbo.swiftpm/Audio/` — AVAudioSession (48 кГц, буфер 256), один AVAudioSourceNode → `AudioCore.render`; хранилище сэмплов.
- `JAMbo.swiftpm/UI/` — SwiftUI. `JAMbo.swiftpm/Resources/` — PrivacyInfo.xcprivacy.
- `CoreTests/` — сборка и тесты Core на Linux и Mac (`Sources/Core` — ссылка на `JAMbo.swiftpm/Core`); эталоны веба — `CoreTests/golden`, код сверок — `Tests/CoreTests/Golden` (SELF-TEST из приложения убран 1.11 — облегчение сборки).
- `tools/` — install-swift-linux.sh, swift-env.sh; генераторы эталонов (jambo, fx, master, eq, icons).

## Проверка
- Облако: `ios/tools/install-swift-linux.sh` (один раз), затем `. ios/tools/swift-env.sh && cd ios/CoreTests && swift test`. UI и Audio компилирует Xcode в GitHub Actions (Swift build profile). Для проверки в Swift Playgrounds и прослушивания у пользователя только iPad.
- iPad: порядок регистрации версии и упаковки описан в [AGENTS.md](../AGENTS.md). Прототип — ZIP его папки .swiftpm.
- Замер сборки ([calibrate]) — только когда правка заметно добавляет код (новая функция, крупная правка интерфейса) или сборка на iPad снова не с первого раза. Небольшие правки (логика в нескольких строках, цвета, подписи, комментарии) — без замера: коммит, push и архив сразу; ошибку компиляции, если будет, пришлёт пользователь (решение пользователя, 18.11; напоминал не раз).
- Package.swift — в виде, который создаёт Playgrounds; структурные правки через Playgrounds. Номер версии при выдаче записывает инструмент упаковки. Значок — только `.placeholder(icon: …)`.

## Правила кода
- Swift 5 (не режим Swift 6), минимальная iPadOS 18. Только Swift и фреймворки Apple: без C/C++/Objective-C целей, сторонних пакетов, unsafeFlags, своих entitlements и ключей Info.plist (исключение: UIBackgroundModes: audio, additionalInfoPlistContentFilePath; проверять после правки манифеста). Атомарные значения — Synchronization (запасной вариант — os_unfair_lock с tryLock).
- Файл не длиннее ~600 строк; тело View короче ~40 строк.
- Компилятор Playgrounds медленный («unable to type-check in reasonable time»): выражения — по шагам с явными типами, числовые константы — готовым числом, массивы-литералы ≤ ~100 элементов (данные — из Resources).
- Объём сборки: при повторных попытках в Playgrounds сравнить строку CALIBRATION для текущей и предыдущей версии в Swift build profile. История замеров и порядок калибровки — .claude/skills/swift-build-size/SKILL.md. Ориентир для Resources — около 2 МБ; новые головы и комнаты поставлять отдельными пакетами для IMPORT. Меню и формы — списком (MenuChoice, MenuChoiceRow, FormRows), ветки if/switch и длинные цепочки модификаторов в больших видах — AnyView. Набор значений, который лежит во многих видах или часто копируется (тема, описание параметра), — неизменяемый final class, не структура (Theme, ParamDef, EditorColors): копия класса — одна ссылка, у структуры — функции копирования каждого поля в каждом виде.
- Имена своих типов не совпадают с типами SwiftUI и Foundation (Scene, View, Text, Color, Path…): Core и UI — один модуль.
- Колбэк (AudioCore.render и всё, что он зовёт): без выделения памяти, блокировок, ARC-объектов, созданных в колбэке, Objective-C, print и растущих Swift-коллекций; final-классы, UnsafeMutablePointer, @inline(__always) на горячих функциях; денормалы в обратных связях гасить вручную. Каждый новый вызов в колбэке проверять по этому списку. MULTICORE (17.11): дорожки синта — задания RenderPool на помощниках в аудио-группе (группа и os_workgroup — через AudioUnitGetProperty и dlsym: в Swift API закрыт); всё, что пишет задание дорожки, — своё у дорожки (буферы кусков — дорожка·chunk), общее — до или после заданий; SWIFT_MILESTONE_S14.md «Многоядерный режим».
- Playgrounds собирает отладочную версию (без оптимизации). В горячих циклах DSP: без вызовов функций из других файлов на каждом отсчёте (встраивание — только внутри файла), состояние класса — в локальных переменных на блок, циклы while, без обобщённых преобразований чисел, глобальные константы других файлов — в локальную переменную, enum с raw value не сравнивать в цикле. Проверка — сверка с эталонами.
- UI → аудио: CoreEvent через SPSCQueue и AtomicFloat; аудио → UI: атомарные значения и кольцевые буферы, UI читает по таймеру. Экземпляры движков и буферы создаются вне колбэка.
- DSP — сверка с эталонами веба (по отсчётам ≤ −60 dB или третьоктавные полосы ±0,5 dB), каждый эталон — в тестах Core (CoreTests/golden). Эталоны Web Audio (узлы браузера) — настоящий код веба в headless Chromium через протокол отладки (образец — tools/eq/golden.mjs).
- UI: ручки, шаги, сетки, метры, спектры — Canvas; состояние — @Observable; без перерисовки всего экрана каждый кадр. Анимации — FrameTimeline (общие часы FrameClock, 60 / 30 / 10 Гц), не TimelineView(.animation); каждый кадр обновлять только то, что движется (подписи, регуляторы, жесты — вне анимации); ход игры — через узкие наблюдаемые значения (openPosShown, flashCells, playLock), не общие массивы (17.11, замер нагрузки). Вид с индексом читает данные с проверкой границ. Общий DragGesture от 0 px на контейнере перехватывает кнопки внутри — кнопки и меню держать вне него. Пока открыто меню поверх поля с жестами, поле касаний не принимает.
- Меню: низ не ниже верха кнопок дорожек; что не помещается — прокрутка пальцем (MenuScroll) с тонкой полосой справа.
- Надписи — на английском, комментарии и документы — по-русски. Окна закрываются квадратным ✕ (кроме микшера и окон модулей мастера — двойной тап по MIX или MST).
- Swift-файлы из bash через heredoc в кавычках ('EOF') — с одинарной обратной косой: `\(x)`.
- Каждая веха — docs/SWIFT_MILESTONE_Sx.md: что сделано, что проверено, что открыто, подробности устройства.

## Постоянные технические решения
- Частота DSP 48 кГц, системный микшер приводит другую частоту устройства. Plaits в Swift отсутствует. FX сверять с эталонами, учитывая актуальные изменения Swift.
- BACKGROUND AUDIO по умолчанию ON; разрешения Microphone и Camera через Capabilities при использовании соответствующих функций.
- Сохранённые проекты и пресеты: не нарушать совместимость; при изменении модели предусмотреть миграцию.
- Подробности поведения — тематические docs/ai/ (индекс в корневом CLAUDE.md). Прежние решения, включая отличия от веба, сохранены целиком в docs/archive/ios-CLAUDE-pre-integration.md; открывать только нужный раздел, сверять с текущим кодом. Вехи — docs/SWIFT_MILESTONE_Sx.md.

## Где искать
| Задача касается… | Файл |
|---|---|
| каркаса, AudioHost, CPU, тест-тона | docs/SWIFT_MILESTONE_S0.md |
| секвенсора, ручек и p-lock, страниц, UNDO, пианоролла, записи, сетки паттернов, клипов | docs/SWIFT_MILESTONE_S1.md |
| сэмплера, микшера, окна сэмпла, редактора, загрузки файлов, MIX | docs/SWIFT_MILESTONE_S2.md |
| Plaits, голосов синта, своих движков, WTABLE, иконок, SELF-TEST | docs/SWIFT_MILESTONE_S3.md |
| FX, посылов, Sidechain, MOD, MORPH | docs/SWIFT_MILESTONE_S4.md |
| мастера, EQ, спектров, метров, скопа | docs/SWIFT_MILESTONE_S5.md |
| окон модулей мастера, пресетов модулей | docs/SWIFT_MILESTONE_S6.md |
| EQ Dynamic и M/S, пресетов EQ | docs/SWIFT_MILESTONE_S7.md |
| пианоролла, нот с длиной и velocity, клавиатуры | docs/SWIFT_MILESTONE_S8.md |
| проектов, автосохранения, SETTINGS, LEVEL, MORPH (ALL TRACKS, RETURN), LICENSES | docs/SWIFT_MILESTONE_S9.md |
| перехода MIX, строки PREV, кроссфейдера, мультитача сетки паттернов | docs/SWIFT_MILESTONE_S10.md |
| импорта и экспорта проекта, конвертера проекта веба, библиотеки, стемов, REC | docs/SWIFT_MILESTONE_S11.md |
| движков синта S12 (ударные, SUB, ручка 1.4, KEY VELOCITY, Swing), щелчка монофонических нот | docs/SWIFT_MILESTONE_S12.md |
| MIDI: CoreMIDI, маппинга, LEARN, MIDI MAP, обратной связи, SYNC и клока, Bluetooth MIDI | docs/SWIFT_MILESTONE_S13.md |
| правок интерфейса, замеров и оптимизации (S14) | docs/SWIFT_MILESTONE_S14.md |
| аранжировщика: данные, игра в колбэке, экран, секции, петля, перенос из сетки, запись с AUTO, автоматизация на таймлайне, окно AUTO, раскладка экрана в одном масштабе (строка кнопок, низ — 3 строки дорожек), REF, темп файла | docs/SWIFT_MILESTONE_S15.md |
