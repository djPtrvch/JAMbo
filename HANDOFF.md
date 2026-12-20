# HANDOFF JAMbo

## Текущее состояние

| Сведения | Ревизия или версия |
|---|---|
| Рабочая ветка | [integration/jambo-stable](https://github.com/djPtrvch/JAMbo/tree/integration/jambo-stable) |
| Актуальная ревизия приложения | [`69cb90d28b4ac9777d4004ed38281564581a7125`](https://github.com/djPtrvch/JAMbo/commit/69cb90d28b4ac9777d4004ed38281564581a7125) |
| Последняя подтверждённая на iPad ревизия (0.1) | [`2d0552cfd8a82a4492a9e2a33e6dd379bd99e72e`](https://github.com/djPtrvch/JAMbo/commit/2d0552cfd8a82a4492a9e2a33e6dd379bd99e72e). Пользователь подтвердил работу MIDI-управления и подсветки по Bluetooth MIDI |
| Совместимая прошивка JAMboPAD | Factory 005 **0.9.12**, [ревизия прошивки `9d324bfc`](https://github.com/djPtrvch/SMC-Pad-Controller/commit/9d324bfc18a0bdf3ddb2506520d36b2d5bb6b107), [программатор](https://djptrvch.github.io/SMC-Pad-Controller/sincoota-005-buttons/) |
| Стабильная ветка | [swift](https://github.com/djPtrvch/JAMbo/tree/swift) |

- Объединены MIDI-ревизия `2d0552cfd` и HEAD калибровки DIO `98af8bd7` с изменением DSP `43c842dd`. Сверка 570 отслеживаемых файлов под `ios/` подтвердила совпадение с объединением изменений обеих веток. Предыдущий HEAD рабочей ветки `5b04f7d4` входит в историю объединённой ревизии.
- На Linux со Swift 6.0.3 прошли все 723 Core-теста, включая MIDI, контроллеры и уровни DIO.
- Xcode собрал Debug для iOS ARM64 и проверил ресурсы приложения. В Swift 5 прошёл разбор исходников, стенд MIDI подтвердил копирование нот, длины и параметр-локов, работу пустого источника и одиночный тап. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/50679041089)
- Проверки на физическом iPad для объединённой ревизии открыты. Нужны проверка Bluetooth и USB MIDI с JAMboPAD, копирование шага и прослушивание DIO с разными уровнями Resonance.

## Duck — подготовка проверки на iPad

- Общая огибающая для всех движков и приглушаемых посылов. Плавные края атаки и возврата, непрерывный уровень и наклон при повторном триге. Минимум ATTACK — 5 мс, RELEASE — 10–1000 мс и CURVE — 0–100 %. Линия и точка предпросмотра используют функции DSP. [Спецификация FX](https://github.com/djPtrvch/JAMbo/blob/69cb90d28b4ac9777d4004ed38281564581a7125/docs/ai/fx-eq.md)
- Стенд Swift 6.0.3: 44,1, 48 и 96 кГц, 28, 40, 55 и 80 Гц, 16 фаз, глубина 100 %, RELEASE 10 мс, CURVE 0/50/100, одиночные и повторные триги. В 50-мс окне максимальный RMS остатка от изменения громкости выше 1 кГц при ATTACK 1/3/5 мс составил −41,9/−52,9/−55,0 dBFS. Для проверки на устройстве выбран минимум 5 мс.
- Swift 6.0.3 на Linux: прошли все 726 Core-тестов. Изменённые UI-файлы прошли синтаксический разбор в режиме Swift 5.
- На iPad в Swift Playgrounds проверить ANALOG и SUB на протяжённой низкой ноте при Duck 100 %, ATTACK 5 мс, RELEASE 10 мс и CURVE 0/100. Послушать одиночные триги и рэтчеты при разных фазах, сравнить точку предпросмотра с кривой. Подтверждение отсутствия слышимых щелчков открыто.

## Реестр выдачи

Формат новых выдач — `0.N`, где `N` также записывается в `bundleVersion`. История манифеста содержит исходную пару `0.1` / `1`, общую для старых ревизий. GitHub Releases и версионных тегов JAMbo на момент перехода нет. Первый номер новой последовательности — `0.2`; строки `0.1` фиксируют известные ревизии прежней схемы.

| Версия | Ветка приложения | SHA приложения | Статус проверки |
|---|---|---|---|
| `0.1` | `codex/button-mode-switching` | `2d0552cfd8a82a4492a9e2a33e6dd379bd99e72e` | Историческая. 719 Core-тестов, подтверждены Bluetooth MIDI и подсветка на iPad. |
| `0.1` | `integration/jambo-stable` | `643b4b25d09356b4873a35f93e436ffb49ee1628` | Историческая. 723 Core-теста, Debug iOS ARM64; проверка на iPad открыта. |
| `0.2` | `integration/jambo-stable` | `69cb90d28b4ac9777d4004ed38281564581a7125` | 726 Core-тестов на Linux, разбор UI в Swift 5, стенд Duck с ATTACK 1/3/5 мс. Сборка и прослушивание на iPad открыты. |

## Параллельные ветки

| Ветка | Назначение и статус |
|---|---|
| [codex/playgrounds-single-target](https://github.com/djPtrvch/JAMbo/blob/eb5580301f09525cdfb933884793bb97cd3428be/HANDOFF.md) | Эксперимент облегчения сборки с одной целью Swift. Подтверждённый функциональный эталон указан в журнале эксперимента. |
| [codex/playgrounds-lifecycle-diagnostic](https://github.com/djPtrvch/JAMbo/blob/aa80cfff1989e65ca69f7e18938c450a50f2847f/HANDOFF.md) | Диагностика фонового режима и повторного запуска. Проверка доставки уведомлений на iPad открыта. |
| [codex/playgrounds-lifecycle-two-modules](https://github.com/djPtrvch/JAMbo/blob/ccbc64c764110286e19b665887028cf46c856097/HANDOFF.md) | Контрольное двухмодульное сравнение жизненного цикла. В журнале зафиксирован сбой сборки на iPad. |
| [codex/playgrounds-modular](https://github.com/djPtrvch/JAMbo/blob/ad839b55924b5bd18579d3232c5c032100289a4a/HANDOFF.md) | Трёхмодульная основа и диагностика запуска. Дальнейшая разработка поведения продолжилась в `codex/playgrounds-modular-controls` и рабочей ветке. |
| [codex/playgrounds-build-footprint](https://github.com/djPtrvch/JAMbo/blob/53938a0f/HANDOFF.md) | Замеры компиляции и сравнение конфигураций ARM64. Сохранена как контрольный эксперимент. |
| [codex/jambo-midi-dio-integration](https://github.com/djPtrvch/JAMbo/tree/codex/jambo-midi-dio-integration) | Исходная ветка интеграции, её результат уже опубликован как рабочая база `integration/jambo-stable`. |
| [codex/button-mode-switching](https://github.com/djPtrvch/JAMbo/tree/codex/button-mode-switching), [codex/dio-level-calibration](https://github.com/djPtrvch/JAMbo/tree/codex/dio-level-calibration) | Источники объединённой рабочей ревизии. MIDI подтверждён на iPad, отдельное прослушивание обновлённого DIO открыто. |

## История и контрольные точки

- Предыдущий удалённый HEAD рабочей ветки `b2c2b55552c122156cdbde23e0a8a6c9fb59888c` менял только документацию после ревизии приложения. [Журнал интеграции](https://github.com/djPtrvch/JAMbo/blob/b2c2b55552c122156cdbde23e0a8a6c9fb59888c/HANDOFF.md)
- Контрольный HEAD `swift` перед переносом документации — `4dbe28c89b93e0c90a0ea6f23dee881142da943c`. Подтверждение на iPad относится к указанному выше SHA MIDI-ветки.
- В старых ветках HANDOFF и инструкции описывают состояние на момент соответствующей задачи. Текущий рабочий SHA, подтверждение и реестр обновляются здесь.

- Централизация правил и версий завершена без изменения кода приложения. В отдельных рабочих копиях проверены одинаковые центральные документы, выбор рабочей базы, конкурентные выдачи и сохранение номера при повторе. Тестовые номера использовались в отдельном Git-репозитории. Новый архив пользователю в рамках этой задачи не выдавался.
