# HANDOFF JAMbo

## Текущее состояние

| Сведения | Ревизия или версия |
|---|---|
| Последняя зарегистрированная выдача | **0.19**, [`2ea0dab5ae60b9bc040209b8eb3af3ba36f277dc`](https://github.com/djPtrvch/JAMbo/commit/2ea0dab5ae60b9bc040209b8eb3af3ba36f277dc) — оптимизация отрисовки SAMPLER, проверка на iPad открыта. |
| Рабочая ветка | [integration/jambo-stable](https://github.com/djPtrvch/JAMbo/tree/integration/jambo-stable) |
| Ревизия общей рабочей базы (0.18) | [`32456bc89f428d0c4f64da29b5052f44a69bfc00`](https://github.com/djPtrvch/JAMbo/commit/32456bc89f428d0c4f64da29b5052f44a69bfc00) — принятая пользователем сборка. |
| HEAD общей рабочей ветки | [`e3c464e078e4282384d6089087c19c4fcd3d2551`](https://github.com/djPtrvch/JAMbo/commit/e3c464e078e4282384d6089087c19c4fcd3d2551) — исходники 0.18 и описание сочетаний JAMboPAD. Новые задачи начинать с проверенного HEAD `integration/jambo-stable`. |
| Неинтегрированные изменения | Все изменения выпуска 0.18 вошли в общую рабочую ветку. Оптимизация отрисовки SAMPLER ожидает проверки на iPad ([`2ea0dab5`](https://github.com/djPtrvch/JAMbo/commit/2ea0dab5ae60b9bc040209b8eb3af3ba36f277dc)). |
| Предыдущая подтверждённая на iPad ревизия Tonal Balance (0.9) | [`f951d1d7bd1f7e8e56d49998ffaa1cea6290b6ac`](https://github.com/djPtrvch/JAMbo/commit/f951d1d7bd1f7e8e56d49998ffaa1cea6290b6ac). Пользователь подтвердил работу 0.9 и оставил Tonal Balance без изменений для дальнейшей оценки в обычных сессиях. |
| Последняя подтверждённая на iPad ревизия приложения (0.18) | [`32456bc89f428d0c4f64da29b5052f44a69bfc00`](https://github.com/djPtrvch/JAMbo/commit/32456bc89f428d0c4f64da29b5052f44a69bfc00) — переключение EQ сочетанием BT + KNOB BANK на правом JAMboPAD с Factory 005 0.9.16. |
| Совместимая прошивка JAMboPAD для 0.4 | Factory 005 **0.9.13**, [ревизия прошивки `046aeca`](https://github.com/djPtrvch/SMC-Pad-Controller/commit/046aeca59d9051692794532d2ea793dbff977d12), [программатор](https://djptrvch.github.io/SMC-Pad-Controller/sincoota-005-buttons/) |
| Стабильная ветка | [swift](https://github.com/djPtrvch/JAMbo/tree/swift) |

**JAMbo 0.13 — предыдущая общая рабочая база.** Пользователь сообщил «всё работает, продолжаем» и принял объединённую сборку [`6d53065f759197eee2f1cbf86562a9d0110e807f`](https://github.com/djPtrvch/JAMbo/commit/6d53065f759197eee2f1cbf86562a9d0110e807f). Устройство и объём проверки пользователь не уточнил. В историю вошли 0.11 (`f3652345`) и 0.12 (`34f0e8fb`). Прошли 747 Core-тестов на Swift 6.0.3/Linux, целевые повторные тесты Shift + SAVE и DIO, разбор Swift 5, Debug-сборка iOS ARM64 и проверка ресурсов. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51921650905)

- 22.12.2026 общая рабочая ветка продвинута fast-forward от 0.9 до HEAD 0.10 RC3 с документацией. Проверка истории показала 5 коммитов впереди, 0 позади; Tonal Balance из 0.9 сохранён. Новая сборка не выполнялась.

### Историческая интеграция MIDI и DIO (до 0.9)

- Объединены MIDI-ревизия `2d0552cfd` и HEAD калибровки DIO `98af8bd7` с изменением DSP `43c842dd`. Сверка 570 отслеживаемых файлов под `ios/` подтвердила совпадение с объединением изменений обеих веток. Предыдущий HEAD рабочей ветки `5b04f7d4` входит в историю объединённой ревизии.
- На Linux со Swift 6.0.3 прошли все 723 Core-теста, включая MIDI, контроллеры и уровни DIO.
- Xcode собрал Debug для iOS ARM64 и проверил ресурсы приложения. В Swift 5 прошёл разбор исходников, стенд MIDI подтвердил копирование нот, длины и параметр-локов, работу пустого источника и одиночный тап. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/50679041089)
- Проверки на физическом iPad для объединённой ревизии открыты. Нужны проверка Bluetooth и USB MIDI с JAMboPAD, копирование шага и прослушивание DIO с разными уровнями Resonance.

## Оптимизация отрисовки SAMPLER

- Ветка [`codex/sampler-waveform-cpu`](https://github.com/djPtrvch/JAMbo/tree/codex/sampler-waveform-cpu), ревизия [`2ea0dab5ae60b9bc040209b8eb3af3ba36f277dc`](https://github.com/djPtrvch/JAMbo/commit/2ea0dab5ae60b9bc040209b8eb3af3ba36f277dc), поверх общей базы 0.18. Указатели воспроизведения в NORMAL и WARP отрисовываются отдельным слоем. Форма волны и огибающая обновляются при изменении параметров редактора, включая перетаскивание маркеров фейда.
- Просмотрена разница исходников. Сборки и тесты по указанию пользователя пропущены. Замер CPU и проверка жестов на iPad открыты.

## Восстановление BT + KNOB BANK справа — 0.18

- Кандидат [`32456bc89f428d0c4f64da29b5052f44a69bfc00`](https://github.com/djPtrvch/JAMbo/commit/32456bc89f428d0c4f64da29b5052f44a69bfc00) в [`codex/jambo-master-eq-pads`](https://github.com/djPtrvch/JAMbo/tree/codex/jambo-master-eq-pads) поверх 0.17. Сочетание BT + KNOB BANK на правом блоке снова переключает EQ. Одиночный KNOB BANK сохраняет UNDO. Удержание BT на левом блоке при нажатии правого KNOB BANK подавляет обычное действие кнопки.
- Factory 005 0.9.16 опубликована. Образ сборки [`c7a61e3e3910435943e51be18828b773ec43c34a`](https://github.com/djPtrvch/SMC-Pad-Controller/commit/c7a61e3e3910435943e51be18828b773ec43c34a) совпал с публичным образом и занимает 148 408 из 148 416 байт. Прошли стендовые тесты Bluetooth и EQ с ASan/UBSan. [Конфигуратор](https://djptrvch.github.io/SMC-Pad-Controller/sincoota-005-buttons/?web=0.9.16-51991614674) · [Сборка прошивки](https://github.com/djPtrvch/SMC-Pad-Controller/actions/runs/51991396952) · [Деплой](https://github.com/djPtrvch/SMC-Pad-Controller/actions/runs/51991614674).
- Пользователь принял JAMbo 0.18 после проверки. Подтверждённый сценарий на iPad — переключение EQ сочетанием BT + KNOB BANK на правом JAMboPAD с Factory 005 0.9.16. Разбор Swift 5, 752 Core-теста и стенд переключения EQ прошли.
- Общая рабочая ветка продвинута fast-forward до [`e3c464e078e4282384d6089087c19c4fcd3d2551`](https://github.com/djPtrvch/JAMbo/commit/e3c464e078e4282384d6089087c19c4fcd3d2551). Дерево `ios/` совпадает с выданной версией 0.18. [Описание сочетаний](https://github.com/djPtrvch/JAMbo/blob/e3c464e078e4282384d6089087c19c4fcd3d2551/docs/ai/settings-midi-sync.md#жесты-и-обратная-связь-jambopad)

## EQ мастера, сочетания JAMboPAD и сброс фейдов — 0.17

- Ветка [`codex/jambo-master-eq-pads`](https://github.com/djPtrvch/JAMbo/tree/codex/jambo-master-eq-pads), ревизия [`8f08f02610a7d2cce0a1b299fc64f9f3328ffb3c`](https://github.com/djPtrvch/JAMbo/commit/8f08f02610a7d2cce0a1b299fc64f9f3328ffb3c), поверх 0.16. В EQ мастера работают верхние восемь пэдов правого блока, нижние погашены и не вызывают действия скрытого окна. При закрытии EQ возвращается текущий банк.
- BT + KNOB BANK слева включает или выключает ARP выбранной дорожки, включая дорожку из режима CHORD. На правом блоке BT + UNDO подавляется, одиночный UNDO сохранён. Factory 005 **0.9.15**, [исходники](https://github.com/djPtrvch/SMC-Pad-Controller/commit/a27f41bf7abb0086bdfc4f7789f26f798fd536b0), [конфигуратор](https://djptrvch.github.io/SMC-Pad-Controller/sincoota-005-buttons/), [публикация](https://github.com/djPtrvch/SMC-Pad-Controller/actions/runs/51988126422).
- Двойной тап по одному маркеру фейда возвращает его к краю сэмпла (0 мс) одной записью UNDO. Длина второго фейда сохраняется.
- Прошли 22 целевых Core-теста, стенды жестов, ARP и MIDI-кадров, разбор Swift 5, сборка iOS ARM64 и проверка ресурсов. Проверка на физическом iPad и JAMboPAD открыта. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51987711088)

## Стрелки и форма волны фейдов — 0.16

- Ветка [`codex/sampler-live-fades`](https://github.com/djPtrvch/JAMbo/tree/codex/sampler-live-fades), ревизия [`55415399c4d8fdfc67b7add364c000d8f1d27430`](https://github.com/djPtrvch/JAMbo/commit/55415399c4d8fdfc67b7add364c000d8f1d27430), поверх 0.15. Кривая каждого фейда примыкает к низу вертикальной грани его стрелки. В обычном редакторе огибающая меняет высоту столбцов обоих каналов сразу при движении стрелки.
- Прошли 23 целевых теста сэмплера, стенд координат и огибающей, разбор Swift 5, сборка iOS ARM64 и проверка ресурсов. Проверка на физическом iPad открыта. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51985501091)

## Fade In / Fade Out — 0.15

- Ветка [`codex/sampler-live-fades`](https://github.com/djPtrvch/JAMbo/tree/codex/sampler-live-fades), ревизия [`c917679869d2e862234886d16a2195bfd90aec2d`](https://github.com/djPtrvch/JAMbo/commit/c917679869d2e862234886d16a2195bfd90aec2d), база 0.14 (`c9f819aa`). Жёлтые треугольники в полосе слайсов, S-кривая и затемнение, миллисекунды во время касания. Одна запись UNDO на перетаскивание.
- Длины сохраняются в проекте по ключу файла. В уже звучащем голосе изменение подхватывается со сглаживанием. Фейды, запечённые в копию файла версией 0.14, требуют исходного сэмпла для восстановления.
- Прошли 751 Core-тест, разбор Swift 5, сборка iOS ARM64 и проверка ресурсов. Стенд подтвердил прямое воспроизведение, реверс и Warp. Стенд геометрии прошёл на четырёх ширинах, при зуме и совпадающих границах фейдов. Проверка на iPad открыта. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51952466477)

## Интерфейс, JAMboPAD, FX, MIDI Clock и SUB — 0.14

- Ветка [`codex/ui-controllers-routing-sync`](https://github.com/djPtrvch/JAMbo/tree/codex/ui-controllers-routing-sync), ревизия [`c9f819aa86677fe1ca3cffdf2c8afe79b357ee4e`](https://github.com/djPtrvch/JAMbo/commit/c9f819aa86677fe1ca3cffdf2c8afe79b357ee4e), база 0.13. Заголовки звуков, Random в Save As, встроенная клавиатура, порядок полей EQ и шаг относительных энкодеров, Scope при входе в MST, глобальный FX Routing, живой MIDI Offset и угловые ручки Fade In / Fade Out. Создание и копирование паттерна с контроллера сохраняет текущее выделение в превью.
- У SUB порядок LP → LAD → DIO → BP. Стенд при 48 кГц проверил 72 комбинации частоты среза, резонанса, ноты и размера блока, включая обратный порядок и быструю смену. Измерено 5 515 776 отсчётов двух каналов. Максимальный перепад между соседними отсчётами ровно на границе команды — 0,0130 FS.
- Прошли 750 Core-тестов на Linux, разбор Swift 5, Debug-сборка iOS ARM64 и проверка ресурсов. Стенд подтвердил создание и копирование паттернов через MIDI с сохранением выделения. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51948258453)
- Физические верхние восемь пэдов EQ, подсветка и BT + Knob Bank проверены на стенде Factory 005 0.9.14. Чистая сборка прошивки занимает 148 392 из 148 416 байт OTA. Ревизия прошивки [`cb707223a4526e3a9397bf2c1fe44dfafaafc70b`](https://github.com/djPtrvch/SMC-Pad-Controller/commit/cb707223a4526e3a9397bf2c1fe44dfafaafc70b). [GitHub Actions](https://github.com/djPtrvch/SMC-Pad-Controller/actions/runs/51949792948)
- Кандидат ожидает проверки на физическом iPad и JAMboPAD. Профильные спецификации ожидают подтверждения текста.

## DIO и жесты SHIFT — 0.10 RC3 подтверждён на iPad

- У DIO сохранена модель RC2, а плавная компенсация Cutoff и Resonance применяется после фильтра. В рабочем диапазоне 450–8000 Гц при Resonance 50–100% медианный подъём к RC2 составил 4,94 дБ RMS. В A/B с одинаковым входом подъём составил 3,48 дБ RMS. Максимальный пик при глубокой модуляции составил −0,45 dBFS. RC3 был общей базой до выпуска 0.13. Калибровка 0.12 вошла в 0.13. [Спецификация фильтра](https://github.com/djPtrvch/JAMbo/blob/89b9c0198bab23bc23fbf7b9c0079389688e1a3e/docs/ai/synth-engines.md)
- Короткий SHIFT + тап переключает поддерживаемый параметр при отпускании. SAVE выполняется после неподвижного удержания от секунды и отпускания ручки с зажатым SHIFT. Движение отменяет обе команды. В MIDI TOUCH поворот нажатого энкодера также отменяет обе команды. [Жесты на экране](https://github.com/djPtrvch/JAMbo/blob/89b9c0198bab23bc23fbf7b9c0079389688e1a3e/docs/ai/ui-layout.md#основная-сетка-ручек-44) · [MIDI TOUCH](https://github.com/djPtrvch/JAMbo/blob/89b9c0198bab23bc23fbf7b9c0079389688e1a3e/docs/ai/settings-midi-sync.md)
- Прошёл 741 Core-тест со Swift 6.0.3 на Linux. Xcode 26.6 собрал Debug для iOS ARM64 и проверил ресурсы. Пользователь подтвердил, что кандидат работает на iPad. Отдельных результатов по MIDI TOUCH и замера CPU на iPad в подтверждении нет. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/50838846799)
- RC3 первоначально выдан как кандидат, 22.12.2026 утверждён пользователем как общая рабочая база. Код приложения соответствует указанному SHA, HEAD дополнительно включает документы.

## Калибровка выхода DIO — 0.12

- Ветка [codex/dio-loudness-calibration](https://github.com/djPtrvch/JAMbo/tree/codex/dio-loudness-calibration), ревизия [`34f0e8fb6403976d392edf0065cdad5e4dda8a13`](https://github.com/djPtrvch/JAMbo/commit/34f0e8fb6403976d392edf0065cdad5e4dda8a13). База — `integration/jambo-stable` на `89b9c019` (0.10 RC3).
- Пользователь решил оставить калибровку 0.12 в текущем виде и отложить дальнейшую настройку. Архив 0.12 выдан. [Спецификация выходной компенсации](https://github.com/djPtrvch/JAMbo/blob/9a5b00f9ca060ea18e9ee47e05b7e027c6a77b96/docs/ai/synth-engines.md)
- Статика, 1760 условий при 48 кГц — пик −1,53 dBFS до колена, 0 срабатываний. В усиленном sweep Cutoff/Resonance срабатывания сократились с 1900 до 278 отсчётов из 1 128 600, пик после колена −0,72 dBFS. В A/B/C разница с LP составила 3,0 LU на пиле и 4,3 LU на басовом паттерне. С LAD в паттерне — 0,9 LU.
- На Linux со Swift 6.0.3 прошли 744 Core-теста. Медианное время CPU на блоках 24 и 128 отсчётов сопоставимо с RC3. Сборка iOS прошла в составе 0.13. Отдельные результаты прослушивания и замеров CPU на iPad не зафиксированы.

## Shift + SAVE во время удержания — 0.11

- Ветка [codex/shift-save-hold](https://github.com/djPtrvch/JAMbo/tree/codex/shift-save-hold), ревизия приложения [`f3652345d7feb9860d6129d0fdfd4b3ff0e39459`](https://github.com/djPtrvch/JAMbo/commit/f3652345d7feb9860d6129d0fdfd4b3ff0e39459). База — HEAD `integration/jambo-stable` (`89b9c0198bab23bc23fbf7b9c0079389688e1a3e`).
- Неподвижное удержание ручки с `SHIFT` от 1 с сохраняет значение по умолчанию один раз во время удержания (`KnobShiftGesture.hold`, `Later.run(1.0)` в `KnobGrid` и `AppModelMidi.midiTouch`). Последующее отпускание или поворот не вызывают повторного сохранения и не запускают `SHIFT + тап`. Сдвиг пальца (от 4 pt) или поворот энкодера до истечения 1 с отменяют таймер и блокируют сохранение и `SHIFT + тап`. Короткое отпускание до 1 с без движения по-прежнему выполняет `SHIFT + тап`.
- Проверки: `git diff --check` и разбор изменённых файлов. Локальная сборка и `swift test` недоступны (Swift не установлен в среде VM); сборка iOS ARM64 и проверка на физическом iPad открыты.
- Правка и её профильная документация вошли в общую базу 0.13.

## Duck — проверка на iPad

- Общая огибающая для всех движков и приглушаемых посылов. Плавные края атаки и возврата, непрерывный уровень и наклон при повторном триге. Минимум ATTACK — 5 мс, RELEASE — 10–1000 мс и CURVE — 0–100 %. Линия и точка предпросмотра используют функции DSP. [Спецификация FX](https://github.com/djPtrvch/JAMbo/blob/69cb90d28b4ac9777d4004ed38281564581a7125/docs/ai/fx-eq.md)
- Стенд Swift 6.0.3: 44,1, 48 и 96 кГц, 28, 40, 55 и 80 Гц, 16 фаз, глубина 100 %, RELEASE 10 мс, CURVE 0/50/100, одиночные и повторные триги. В 50-мс окне максимальный RMS остатка от изменения громкости выше 1 кГц при ATTACK 1/3/5 мс составил −41,9/−52,9/−55,0 dBFS. По результатам стенда выбран минимум 5 мс.
- Swift 6.0.3 на Linux: прошли все 726 Core-тестов. Изменённые UI-файлы прошли синтаксический разбор в режиме Swift 5.
- Пользователь подтвердил работу Duck в JAMbo 0.2 на физическом iPad после выдачи ZIP для проверки слышимых щелчков на ANALOG и SUB.

## Hypnotic Techno, транспонирование шагов и пул GRANULAR

- Ветка задачи [codex/hypnotic-techno](https://github.com/djPtrvch/JAMbo/tree/codex/hypnotic-techno), ревизия приложения [`f4f3cec3aea311baa7db6a4053b4a75b693dbcb5`](https://github.com/djPtrvch/JAMbo/commit/f4f3cec3aea311baa7db6a4053b4a75b693dbcb5). База — `69cb90d28b4ac9777d4004ed38281564581a7125`.
- BASS и LEAD строят повторяемые фигуры с независимыми циклами Rhythm, Pitch, Velocity и Gate. В выборке по 600 восьмитактовых партий с одной гармонией одношаговые ноты — 92,9 % BASS и 94,1 % LEAD, от одной до трёх высот в паттерне. Три-четыре шага — менее 0,3 % нот в каждой роли. Сверка ударных и SLICES с базой по 192 seed дала совпадающие события. В 120 ансамблях с разными длинами и скоростями проверены границы, настройки ARP, Undo и Redo.
- Удерживаемые шаги транспонируются стрелками на октаву, с SHIFT — на ступень гаммы. Команды MIDI PAGE ▲/▼ и OCTAVE ▲/▼ используют ту же операцию. GRANULAR загружает сэмплы через SOURCE, переключает их штатными звуковыми стрелками и хранит пул в папке звуков дорожки.
- Swift 6.0.3 на Linux — 730 Core-тестов. Профильная Debug-сборка iOS ARM64 прошла. Суммарный IR вырос на 4 440 инструкций. Пиковый RSS процесса компилятора — 1125,2 МиБ против 1146,1 МиБ на базе. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/50690249841)
- Пользователь подтвердил, что три изменения в JAMbo 0.3 работают на iPad. Отдельных результатов по USB и Bluetooth для JAMboPAD не указано. [Секвенсор](https://github.com/djPtrvch/JAMbo/blob/codex/hypnotic-techno/docs/ai/sequencer.md#секвенсор) · [GRANULAR](https://github.com/djPtrvch/JAMbo/blob/codex/hypnotic-techno/docs/ai/synth-engines.md#texture-и-granular)

## JAMboPAD MIX и MASTER — подтверждено на iPad

- Ветка [codex/jambopad-channel-button-modes](https://github.com/djPtrvch/JAMbo/tree/codex/jambopad-channel-button-modes), ревизия [`6ff83ab88d92a782e81c14a4966e194726b14398`](https://github.com/djPtrvch/JAMbo/commit/6ff83ab88d92a782e81c14a4966e194726b14398). В историю входят код подтверждённой версии 0.3 и HEAD `integration/jambo-stable`.
- Momentary показывает MIX или MASTER до отпускания и сохраняет подсветку выбранной дорожки. Toggle выполняет постоянный выбор MIX или MASTER, а повторное нажатие возвращает к дорожке. При выборе другой страницы обе стороны получают её подсветку из JAMbo. Toggle с синхронизацией кнопок требует JAMboPAD Factory 005 0.9.13.
- Пользователь подтвердил работу MIX и MASTER в JAMbo 0.4 с Factory 005 0.9.13 на iPad. Отдельные результаты по Bluetooth MIDI и USB MIDI не указаны. [Спецификация управления](https://github.com/djPtrvch/JAMbo/blob/ba7b4b815888b66fa08b429dd5215c3b4e4130b8/docs/ai/settings-midi-sync.md#жесты-и-обратная-связь-jambopad)
- Прошли 730 Core-тестов на Swift 6.0.3/Linux, разбор изменённых файлов в режиме Swift 5, стенд переходов Momentary, Toggle и Switch и [Debug-сборка iOS ARM64](https://github.com/djPtrvch/JAMbo/actions/runs/50759065336). [Сборка прошивки](https://github.com/djPtrvch/SMC-Pad-Controller/actions/runs/50759254761) · [Конфигуратор](https://djptrvch.github.io/SMC-Pad-Controller/sincoota-005-buttons/)

## TONAL BALANCE — проверка на iPad

- Ветка [codex/tonal-balance](https://github.com/djPtrvch/JAMbo/tree/codex/tonal-balance), ревизия приложения [`f93eeefb653f2fa5d10ea806eb44c0050f358c6e`](https://github.com/djPtrvch/JAMbo/commit/f93eeefb653f2fa5d10ea806eb44c0050f358c6e). База — `69cb90d28b4ac9777d4004ed38281564581a7125`.
- MIX показывает BROAD или FINE, при MST то же окно переключается с SCOPE. Точка съёма использует стереокольца гониометра. Профиль REF из ARRANGE строится по 10-му и 90-му процентилям и сохраняется в проекте. Точки с референсом через мастер и хвостом WARP исключаются из анализа микса. [Спецификация](https://github.com/djPtrvch/JAMbo/blob/f93eeefb653f2fa5d10ea806eb44c0050f358c6e/docs/ai/master-chain.md)
- Swift 6.0.3 на Linux — 730 Core-тестов, разбор изменённых UI-файлов в режиме Swift 5, проверка маршрутов A/B и чтения старого REF. Оптимизированный стенд Linux на 2997 стереокадрах — 0,38 мс CPU на обновление и около 0,7 МиБ дополнительного пикового RSS поверх колец. Кольца гониометра выросли суммарно на 192 КиБ. [Debug-сборка iOS ARM64](https://github.com/djPtrvch/JAMbo/actions/runs/50778813495)
- На физическом iPad открыты проверка жестов MIX и MASTER, появления и удаления целевых зон, A/B и WARP с посылами, замеры нагрузки во время игры.

## Визуализация TONAL BALANCE — проверка на iPad

- Ветка [codex/tonal-balance](https://github.com/djPtrvch/JAMbo/tree/codex/tonal-balance), ревизия [`cfc971688a25b54791dc72fe79439fc3c5d35b84`](https://github.com/djPtrvch/JAMbo/commit/cfc971688a25b54791dc72fe79439fc3c5d35b84). База — JAMbo 0.5, `f93eeefb653f2fa5d10ea806eb44c0050f358c6e`.
- В MIX и MASTER подписи режимов в стиле LOUDNESS. У FINE две горизонтальные линии, подписи 20, 100, 1k, 10k и плавные контуры. У BROAD три вертикальные линии. Заголовок осциллоскопа скрыт. Сглаживание анализа FINE — 1/6 октавы. [Спецификация](https://github.com/djPtrvch/JAMbo/blob/cfc971688a25b54791dc72fe79439fc3c5d35b84/docs/ai/master-chain.md)
- Swift 6.0.3 на Linux — синтаксический разбор изменённых UI-файлов в режиме Swift 5. Стенд геометрии проверил крайние уровни, прохождение через измеренные точки, непрерывность касательных и порядок границ на 144 000 отрезках каждой границы. `git diff --check` чист. Визуальная проверка и переключения на iPad открыты.

## Пул GRANULAR в сборке с TONAL BALANCE

- Ветка [codex/granular-pool-on-tonal-balance](https://github.com/djPtrvch/JAMbo/tree/codex/granular-pool-on-tonal-balance), ревизия [`dec59949816a98b57f531d3755d3fb7915d941df`](https://github.com/djPtrvch/JAMbo/commit/dec59949816a98b57f531d3755d3fb7915d941df). База — JAMbo 0.6, `cfc971688a25b54791dc72fe79439fc3c5d35b84`. Из ветки JAMbo 0.3 перенесены коммиты пула GRANULAR и его спецификации.
- SOURCE открывает библиотеку. Удержание сэмпла включает множественный выбор. SELECT ALL отмечает сэмплы открытой папки, LOAD ставит первый и сохраняет пул дорожки. Стрелки звука циклически переключают его сэмплы с сохранением настроек движка. IMPORT принимает несколько аудиофайлов. [Спецификация](https://github.com/djPtrvch/JAMbo/blob/dec59949816a98b57f531d3755d3fb7915d941df/docs/ai/synth-engines.md#texture-и-granular)
- Swift 6.0.3 на Linux — 731 Core-тест, разбор изменённых UI-файлов в режиме Swift 5. Отдельный стенд проверил порядок, переход через край в обе стороны, сохранение ручек и восстановление пула из 1024 источников после записи проекта. Debug-сборка iOS ARM64 и проверка ресурсов прошли. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/50786524359)
- На физическом iPad открыты загрузка папки через SOURCE, импорт нескольких файлов и переключение источников в объединённой сборке.

## Объединение JAMbo 0.4 и 0.7, сглаживание FINE

- Ветка [codex/jambo-unified](https://github.com/djPtrvch/JAMbo/tree/codex/jambo-unified), ревизия [`1ec6ae14215f87a57cdf5f147c41a07510bc4735`](https://github.com/djPtrvch/JAMbo/commit/1ec6ae14215f87a57cdf5f147c41a07510bc4735). В историю входят обе выданные ревизии `6ff83ab8` и `dec59949`. Деревья приложения сверены. Сохранены Hypnotic Techno, транспонирование шагов, пул GRANULAR, управление MIX и MASTER и Tonal Balance.
- В FINE соседние частотные точки сглаживаются по мощности в логарифмической шкале. Границы вычисляются по сглаженным кадрам референса. Профиль v1 пересчитывается по уже существующему REF. BROAD и аудиотракт при доработке FINE сохранены. [Спецификация](https://github.com/djPtrvch/JAMbo/blob/1ec6ae14215f87a57cdf5f147c41a07510bc4735/docs/ai/master-chain.md)
- В сравнении с 0.7 на одинаковом синтетическом сигнале, референсе и шкале −60…0 дБ средняя абсолютная вторая разность жёлтой кривой и обеих границ уменьшилась на 94–95 %. Сходство контуров после октавного усреднения: корреляция 0,975–0,980. Значения BROAD совпали точно, включая границы REF. Стендовые графики просмотрены. Визуальная проверка приложения на физическом iPad открыта.
- Swift 6.0.3 на Linux — 735 Core-тестов, разбор затронутых UI-файлов в режиме Swift 5. Стенд подтвердил Momentary, Toggle, Select и сохранение подсветки, а также однократный пересчёт v1 → v2 из имеющегося SampleData. Debug-сборка iOS ARM64 и проверка ресурсов прошли. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/50806423809)

## Рабочий коридор Tonal Balance

- Ветка [codex/jambo-unified](https://github.com/djPtrvch/JAMbo/tree/codex/jambo-unified), ревизия [`f951d1d7bd1f7e8e56d49998ffaa1cea6290b6ac`](https://github.com/djPtrvch/JAMbo/commit/f951d1d7bd1f7e8e56d49998ffaa1cea6290b6ac). Продолжение JAMbo 0.8 в той же ветке, родитель — `1ec6ae14215f87a57cdf5f147c41a07510bc4735`.
- BROAD и FINE сохраняют естественный разброс 10–90-го процентилей и включают медиану ±2 дБ. Это проверочный допуск в дБ. Шаг профиля — 0,1 дБ. Профиль v2 автоматически пересчитывается в v3 по сохранённому REF. FINE сглаживается в мощности гауссовым ядром с σ 3,25 точки и радиусом 10 точек. Аудиотракт сохранён. [Спецификация](https://github.com/djPtrvch/JAMbo/blob/f951d1d7bd1f7e8e56d49998ffaa1cea6290b6ac/docs/ai/master-chain.md)
- Сравнение выполнено на рендерах кода рисования панели JAMbo на Linux, в раскладках MIX и MASTER. В BROAD серые зоны LOW и LOW MID видны с обеих сторон жёлтых маркеров. При подъёме баса LOW меняется с −4,32 до −0,84 дБ при верхней границе −2,30 дБ. В FINE на том же сигнале, синтетическом референсе и масштабе −60…0 дБ средняя абсолютная вторая разность снижается с 0,657 до 0,093 дБ у микса и с 0,555/0,603 до 0,097/0,098 дБ у границ. На физическом iPad пользователь подтвердил работу 0.9 и визуально отметил улучшение FINE; практическая оценка коридора продолжается в обычных сессиях.
- Swift 6.0.3 на Linux — 736 Core-тестов, разбор UI в режиме Swift 5, стенд миграции сохранённого REF. Debug-сборка iOS ARM64 и проверка ресурсов прошли. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/50812384590)

## Реестр выдачи

Формат новых выдач — `0.N`, где `N` также записывается в `bundleVersion`. История манифеста содержит исходную пару `0.1` / `1`, общую для старых ревизий. GitHub Releases и версионных тегов JAMbo на момент перехода нет. Первый номер новой последовательности — `0.2`; строки `0.1` фиксируют известные ревизии прежней схемы.

| Версия | Ветка приложения | SHA приложения | Статус проверки |
|---|---|---|---|
| `0.1` | `codex/button-mode-switching` | `2d0552cfd8a82a4492a9e2a33e6dd379bd99e72e` | Историческая. 719 Core-тестов, подтверждены Bluetooth MIDI и подсветка на iPad. |
| `0.1` | `integration/jambo-stable` | `643b4b25d09356b4873a35f93e436ffb49ee1628` | Историческая. 723 Core-теста, Debug iOS ARM64; проверка на iPad открыта. |
| `0.2` | `integration/jambo-stable` | `69cb90d28b4ac9777d4004ed38281564581a7125` | 726 Core-тестов на Linux, разбор UI в Swift 5, стенд Duck с ATTACK 1/3/5 мс. Пользователь подтвердил результат проверки Duck на iPad. |
| `0.3` | `codex/hypnotic-techno` | `f4f3cec3aea311baa7db6a4053b4a75b693dbcb5` | 730 Core-тестов, совпадение ударных и SLICES на 192 seed, 120 ансамблей со смешанными длинами и скоростями, Debug iOS ARM64. Пользователь подтвердил работу трёх изменений на iPad. |
| `0.4` | `codex/jambopad-channel-button-modes` | `6ff83ab88d92a782e81c14a4966e194726b14398` | 730 Core-тестов, стенд MIX и MASTER, разбор Swift 5 и Debug iOS ARM64 прошли. Пользователь подтвердил MIX и MASTER на iPad с Factory 005 0.9.13. |
| `0.5` | `codex/tonal-balance` | `f93eeefb653f2fa5d10ea806eb44c0050f358c6e` | 730 Core-тестов на Linux, разбор UI в Swift 5, стенд сигналов, A/B и сохранения профиля, Debug iOS ARM64. Проверка на физическом iPad открыта. |
| `0.6` | `codex/tonal-balance` | `cfc971688a25b54791dc72fe79439fc3c5d35b84` | Разбор UI в Swift 5 на Linux, стенд геометрии графиков, git diff --check. Визуальная проверка на iPad открыта. |
| `0.7` | `codex/granular-pool-on-tonal-balance` | `dec59949816a98b57f531d3755d3fb7915d941df` | 731 Core-тест на Linux, разбор UI в Swift 5, стенд пула из 1024 источников. Debug-сборка iOS ARM64 и проверка ресурсов прошли. Проверка объединённой сборки на iPad открыта. |
| `0.8` | `codex/jambo-unified` | `1ec6ae14215f87a57cdf5f147c41a07510bc4735` | 735 Core-тестов на Linux, стенд MIX/MASTER и миграции REF, сравнение графиков FINE и точное совпадение BROAD. Debug-сборка iOS ARM64 и проверка ресурсов прошли. Проверка на iPad открыта. |
| `0.9` | `codex/jambo-unified` | `f951d1d7bd1f7e8e56d49998ffaa1cea6290b6ac` | 736 Core-тестов на Linux, пересчёт REF и рендеры панелей BROAD/FINE в MIX и MASTER. Debug-сборка iOS ARM64 и проверка ресурсов прошли. Пользователь подтвердил работу на iPad; дальнейшая оценка Tonal Balance в обычных сессиях. |
| `0.10` | `codex/dio-output-compensation` | `6cef99b4d8eeb3e23d6a61f319efb9bd7a70b2d4` | Историческая выдача 0.10 RC3. 741 Core-тест, Debug iOS ARM64; пользователь подтвердил работу на iPad и утвердил её как общую рабочую базу 22.12.2026. |
| `0.11` | `codex/shift-save-hold` | `f3652345d7feb9860d6129d0fdfd4b3ff0e39459` | git diff --check и разбор изменённых файлов; Core-тесты, сборка iOS ARM64 и проверка на iPad открыты. |
| `0.12` | `codex/dio-loudness-calibration` | `34f0e8fb6403976d392edf0065cdad5e4dda8a13` | 744 Core-теста на Linux, разбор Swift 5, DSP-замеры и A/B/C. Сборка iOS ARM64 и проверка на iPad открыты. |
| `0.13` | `codex/jambo-011-012` | `6d53065f759197eee2f1cbf86562a9d0110e807f` | 747 Core-тестов на Linux (Swift 6.0.3), разбор Swift 5, точный diff обеих правок, Debug iOS ARM64 (Xcode 26.6) и проверка ресурсов прошли. Пользователь принял сборку. Устройство и объём проверки не уточнены. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51921650905) |
| `0.14` | `codex/ui-controllers-routing-sync` | `c9f819aa86677fe1ca3cffdf2c8afe79b357ee4e` | 750 Core-тестов, разбор Swift 5, iOS ARM64 и ресурсная проверка прошли. Стенды: 72 сценария смены фильтров SUB без обнаруженных скачков и сохранение выделения при создании паттерна. Проверка на iPad открыта. https://github.com/djPtrvch/JAMbo/actions/runs/51948258453 |
| `0.15` | `codex/sampler-live-fades` | `c917679869d2e862234886d16a2195bfd90aec2d` | 751 Core-тест, разбор Swift 5, iOS ARM64 и сверка ресурсов прошли. Стенд фейдов на четырёх ширинах, двунаправленное воспроизведение и предпрослушка Warp прошли. Проверка на iPad открыта. https://github.com/djPtrvch/JAMbo/actions/runs/51952466477 |
| `0.16` | `codex/sampler-live-fades` | `55415399c4d8fdfc67b7add364c000d8f1d27430` | 23 теста сэмплера, стенд геометрии и амплитуды, разбор Swift 5, iOS ARM64 и ресурсы проверены. Проверка на физическом iPad открыта. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51985501091) |
| `0.17` | `codex/jambo-master-eq-pads` | `8f08f02610a7d2cce0a1b299fc64f9f3328ffb3c` | 22 Core-теста, стенды ARP и жестов фейдов, разбор Swift 5, iOS ARM64 и ресурсы проверены. Factory 005 0.9.15 опубликована и проверена на стенде. Проверка на физическом iPad и JAMboPAD открыта. [GitHub Actions](https://github.com/djPtrvch/JAMbo/actions/runs/51987711088) |
| `0.18` | `codex/jambo-master-eq-pads` | `32456bc89f428d0c4f64da29b5052f44a69bfc00` | Разбор Swift 5, 752 Core-теста и стенд переключения EQ прошли. Factory 005 0.9.16 опубликована. Пользователь подтвердил переключение EQ с правого JAMboPAD в JAMbo 0.18 на iPad. |
| `0.19` | `codex/sampler-waveform-cpu` | `2ea0dab5ae60b9bc040209b8eb3af3ba36f277dc` | Проверен diff. Сборки и тесты пропущены по указанию пользователя. Проверка на iPad и замер CPU открыты. |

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
