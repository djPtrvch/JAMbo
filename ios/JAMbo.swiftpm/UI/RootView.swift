import Core
import SwiftUI
import UniformTypeIdentifiers

/// Главный экран (сверху вниз): верхняя панель, центр, строка дорожек, секвенсор, клавиатура. Низ — ровно
/// три строки дорожек аранжировщика (одна высота строки на весь экран — rowUnit).

struct RootView: View {
    let model: AppModel
    @State private var menuOpen: Bool = false
    /// Верх строки дорожек (низ меню бутерброда).
    @State private var trackTop: CGFloat = 600

    /// Поля экрана сверху и снизу (решение пользователя: без полей; снизу — и без безопасной зоны полоски «домой»).
    static let padTop: CGFloat = 0
    static let padBottom: CGFloat = 0
    private static let statusBarHeight: CGFloat = 24
    /// Верх меню бутерброда: под верхней панелью и зазором.
    static var menuTop: CGFloat { return padTop + Layout.topHeight + Layout.gap }

    var body: some View {
        measuredView { geo in
            let top: CGFloat = max(0, RootView.statusBarHeight - geo.safeAreaInsets.top)
            let size = CGSize(width: geo.size.width, height: max(0, geo.size.height - top))
            // Одна высота строки на весь экран (решение пользователя): окно аранжировщика (под второй строкой) —
            // линейка и 8 строк дорожек; низ (строка дорожек, секвенсор, клавиатура) — ровно 3 строки, его верх — верх
            // шестой дорожки; клавиатура — на остаток.
            let units: (bar: CGFloat, unit: CGFloat) = RootView.units(size.height)
            // Низ — три строки и два зазора: его верх — верх шестой дорожки, над ним — зазор между пятой и шестой.
            let lowerH: CGFloat = 3 * units.unit + 2 * Layout.gap
            let piano: CGFloat = lowerH - Layout.trackHeight - Layout.seqHeight - 2 * Layout.gap
            let layout: Layout = Layout(width: size.width - 24, piano: piano)
            layerStack(alignment: .topLeading) {
                screen(layout, lowerH, units.bar, size.height)
                arrangeMeter(size.height)
                overlays
                if let c = model.choice {
                    AnyView(ChoiceMenu(model: model, state: c, screen: size))
                }
                if model.pianoMenuOpen {
                    AnyView(PianoMenu(model: model, layout: layout, screen: size))
                }
                if model.chordMenuOpen {
                    AnyView(ChordMenu(model: model, layout: layout, screen: size))
                }
                if model.midiLearn.mapTarget != nil {
                    AnyView(MidiMapWindow(model: model, screen: size))
                }
                if model.midiLearn.on {
                    AnyView(LearnBar(model: model)
                        .flexibleFrame(maxWidth: size.width - 32)
                        .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 8))
                }
            }
            .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .coordinateSpace(name: "root")
            .padding(.top, top)
            .background(theme.bg.ignoresSafeArea())
        }
        // Клавиатура (имя дорожки, темп числом) не сдвигает экран: поля ввода — в верхней части.
        .ignoresSafeArea(.keyboard)
        // Снизу — до края экрана (под полоской «домой»); сверху — под строкой состояния, если она видна.
        .ignoresSafeArea(.container, edges: .bottom)
        .fileImporter(isPresented: importing, allowedContentTypes: importTypes,
                      allowsMultipleSelection: !model.importingProject) { result in picked(result) }
        .noticeAlert(model.sampleRec.error ?? "", shown: recError, cancel: false) { model.sampleRec.error = nil }
        // Окно MIDI MAP открыли из списка маппингов — после закрытия снова меню MIDI (страница устройства в DEVICES).
        .onChange(of: model.midiLearn.reopenMenu) { _, r in if r { menuOpen = true } }
        .noticeAlert(model.project.notice ?? "", shown: projectNotice, cancel: false) { model.clearNotice() }
    }

    /// Сообщение при открытии проекта (перевод старой версии: пропавший суб ANALOG, S12).
    private var projectNotice: Binding<Bool> {
        Binding(get: { model.project.notice != nil && model.sampleRec.error == nil },
                set: { if !$0 { model.clearNotice() } })
    }

    /// REC: запись не началась (нет доступа к входу) — окно с сообщением.
    private var recError: Binding<Bool> {
        Binding(get: { model.sampleRec.error != nil }, set: { if !$0 { model.sampleRec.error = nil } })
    }

    /// Типы файлов выбора: устройства MIDI — JSON, профили коррекции — текст, проект и библиотека — любые, иначе — аудио.
    private var importTypes: [UTType] {
        if model.midiLearn.importing { return [.json] }
        if model.importingPhones { return [.text] }
        if model.importingHeads { return [.zip] }
        // Сэмплы — аудио и видео (8.11: из видео берётся только звук, SampleStore.decodeMedia).
        return model.importingProject || model.importingLibrary ? [.data] : [.audio, .movie]
    }

    /// Выбранные файлы: устройства MIDI, пакеты голов, профили коррекции наушников, библиотека, проект (IMPORT, один .jambo) или сэмплы (LOAD).
    private func picked(_ result: Result<[URL], Error>) {
        if model.midiLearn.importing {
            model.midiLearn.importing = false
            if case .success(let urls) = result { model.importDeviceFiles(urls) }
            return
        }
        if model.importingHeads {
            model.importingHeads = false
            if case .success(let urls) = result { model.headsImport(urls) }
            return
        }
        if model.importingPhones {
            model.importingPhones = false
            if case .success(let urls) = result { model.phonesImport(urls) }
            return
        }
        if model.importingLibrary {
            model.importingLibrary = false
            if case .success(let urls) = result { model.libImport(urls) }
            return
        }
        if model.importingProject {
            model.importingProject = false
            if case .success(let urls) = result, let url = urls.first { model.importProjectFile(url) }
            return
        }
        if case .success(let urls) = result { model.importFiles(urls) } else { model.importTarget = nil }
    }

    /// Выбор файлов (LOAD, IMPORT): «Файлы» iPad и iCloud Drive; сэмплов можно сразу несколько.
    private var importing: Binding<Bool> {
        Binding(get: { model.importing }, set: { model.importing = $0 })
    }

    /// Строка кнопок (bar: стрелки папки над превью и стрелки страниц над миниатюрами, вторая строка аранжировщика,
    /// верхние строки EQ, окон мастера, редактора сэмпла и библиотеки) и высота строки дорожки аранжировщика (unit).
    /// Аранжировщик — от низа строки кнопок до низа экрана: линейка, 8 строк и 7 зазоров; низ экрана — 3 строки и
    /// 2 зазора; центр — над низом; колонка над двумя парами кнопок — 9 равных строк (строка кнопок и 8 миниатюр;
    /// под строкой кнопок — основной зазор, между миниатюрами — 4; решение пользователя). bar зависит от центра, центр — от unit, unit — от bar: решается
    /// последовательными приближениями (сходится за несколько шагов).
    static func units(_ h: CGFloat) -> (bar: CGFloat, unit: CGFloat) {
        let g: CGFloat = Layout.gap
        let centerTop: CGFloat = RootView.padTop + Layout.topHeight + g
        let rows: CGFloat = CGFloat(PagesColumn.rows)
        var bar: CGFloat = 40
        var unit: CGFloat = 60
        var k: Int = 0
        while k < 12 {
            let window: CGFloat = h - RootView.padBottom - (centerTop + bar + Layout.barGap)
            unit = max(20, (window - ArrMetrics.top - 7 * g) / 8)
            let lowerH: CGFloat = 3 * unit + 2 * g
            let center: CGFloat = h - RootView.padBottom - centerTop - lowerH - g
            let pages: CGFloat = center - 2 * Layout.pairHeight - 2 * g
            // Строка кнопок, зазор barGap, 8 миниатюр с зазорами spacing — 9 строк одной высоты.
            let rest: CGFloat = pages - Layout.barGap - PagesColumn.spacing * (rows - 1)
            bar = max(24, rest / (rows + 1))
            k += 1
        }
        return (bar, unit)
    }

    private func screen(_ layout: Layout, _ lowerH: CGFloat, _ bar: CGFloat, _ h: CGFloat) -> some View {
        // Перенос клипа из сетки на ARRANGE (AppModelCarry): аранжировщик открыт поверх, а сетка остаётся под ним
        // (почти прозрачной), пока палец не отпущен, — её жест не прерывается.
        let carrying: Bool = model.clipCarry != nil
        // Пианоролл из аранжировщика — внутри окна аранжировщика (arrangeArea), поверх всего.
        let arrange: Bool = model.arrangeView && model.browser == nil
            && (!model.patternView || model.clipCarry?.overArrange == true)
        return verticalStack(spacing: Layout.gap) {
            TopBar(model: model, menuOpen: $menuOpen)
            layerStack(alignment: .top) {
                if !arrange || carrying {
                    AnyView(main(layout, lowerH, h).opacity(arrange ? 0.001 : 1))
                }
                if arrange {
                    AnyView(arrangeArea(layout, lowerH, bar))
                }
            }
        }
        .onChange(of: lowerH, initial: true) { _, h in model.arrLowerH = h }
        .onChange(of: bar, initial: true) { _, b in model.barH = b }
        .padding(.horizontal, 12)
        .padding(.top, RootView.padTop)
        .padding(.bottom, RootView.padBottom)
    }

    /// Обычный экран: центр и низ (высоты — явно, h — высота экрана). STEPS сетки паттернов выключена — как STEPS
    /// аранжировщика: строки дорожек, секвенсора и клавиатуры нет; на их месте — следующие строки сетки (решение
    /// пользователя: клипы и кнопки не растягиваются и не сдвигаются — строки той же высоты, сколько поместится).
    private func main(_ layout: Layout, _ lowerH: CGFloat, _ h: CGFloat) -> AnyView {
        // Центр: экран без полей сверху и снизу (RootView.padTop, padBottom), верхней панели, низа и двух зазоров.
        let centerH: CGFloat = max(0, h - RootView.padTop - RootView.padBottom - Layout.topHeight - lowerH - 2 * Layout.gap)
        let tall: Bool = model.patternView && model.project.gridHideSteps
        let rowH: CGFloat = GridGeometry.rowH(centerH, rows: Params.gridRows)
        let pitch: CGFloat = max(1, rowH + PatternGrid.rowGap)
        // Строка может зайти в нижнее поле экрана (padBottom; без поля — только целые строки).
        let more: Int = Int(((Layout.gap + lowerH + RootView.padBottom) / pitch).rounded(.down))
        let rows: Int = tall ? Params.gridRows + more : Params.gridRows
        let gridH: CGFloat = CGFloat(rows) * rowH + CGFloat(rows - 1) * PatternGrid.rowGap
        if tall {
            return AnyView(center(layout).fixedFrame(height: gridH)
                .fixedFrame(height: centerH + Layout.gap + lowerH, alignment: .top)
                // Низ меню бутерброда — низ экрана.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("root")).maxY } action: { trackTop = $0 }
                .onChange(of: rows, initial: true) { _, n in model.gridRowsShown = n })
        }
        return AnyView(verticalStack(spacing: Layout.gap) {
            center(layout).fixedFrame(height: centerH)
            lower(layout).fixedFrame(height: lowerH)
        }
        .onChange(of: rows, initial: true) { _, n in model.gridRowsShown = n })
    }

    /// Аранжировщик (решения пользователя): строка кнопок (ArrangeBar) — сверху, слева на месте строки папки над
    /// превью, справа — на месте верхней миниатюры; под ней окно — до низа экрана (дорожки не схлопываются, прокрутка);
    /// STEPS — строка дорожек, секвенсор и клавиатура поверх трёх нижних дорожек (от верха шестой); AUTO — на том же
    /// месте; KNOBS — окно дорожки с ручками в обычном масштабе поверх линейки и пяти верхних дорожек (строку папки и
    /// верхнюю миниатюру закрывает строка кнопок).
    /// Пианоролл из аранжировщика (решения пользователя): обычного размера — на месте окна ручек, поверх линейки и
    /// верхних дорожек; его кнопки (сетка, VEL, звук) — по центру строки, между кнопками аранжировщика; внизу — дорожки,
    /// STEPS или AUTO, как выбрано кнопками; кнопка окна ручек закрывает пианоролл; закрыли — снова аранжировка.
    private func arrangeArea(_ layout: Layout, _ lowerH: CGFloat, _ bar: CGFloat) -> AnyView {
        return AnyView(arrangeWindow(layout, lowerH, bar, roll: model.rollView))
    }

    private func arrangeWindow(_ layout: Layout, _ lowerH: CGFloat, _ bar: CGFloat, roll: Bool) -> some View {
        let steps: Bool = !model.project.arrange.hideSteps
        return measuredView { g in
            layerStack(alignment: .topLeading) {
                ArrangeWindow(model: model)
                    .fixedFrame(height: max(0, g.size.height - bar - Layout.barGap))
                    .offset(y: bar + Layout.barGap)
                // Во время переноса клипа из сетки центр — сетка паттернов (она уже есть под аранжировщиком).
                // Пианоролл — на месте окна ручек; его кнопки — по центру строки, между кнопками аранжировщика.
                if (roll || model.arrKnobs) && !model.patternView {
                    // Фон — и под зазором снизу (чёрная полоса, как между дорожками): из-под окна ничего не видно.
                    AnyView(center(layout)
                        .fixedFrame(height: max(0, g.size.height - lowerH - Layout.gap))
                        .fixedFrame(height: max(0, g.size.height - lowerH), alignment: .top)
                        .background(theme.bg))
                }
                // Над STEPS и AUTO — чёрная полоса (как под окном ручек): дорожки под окном не видны.
                if model.arrAutoPanel {
                    AnyView(ArrAutoPanel(model: model).fixedFrame(height: lowerH)
                        .padding(.top, Layout.gap).background(theme.bg)
                        .offset(y: g.size.height - lowerH - Layout.gap))
                } else if steps {
                    AnyView(lower(layout).fixedFrame(height: lowerH)
                        .padding(.top, Layout.gap).background(theme.bg)
                        .offset(y: g.size.height - lowerH - Layout.gap))
                }
                ArrangeBar(model: model).fixedFrame(height: bar)
            }
        }
    }

    /// Строка дорожек, секвенсор и клавиатура.
    private func lower(_ layout: Layout) -> some View {
        verticalStack(spacing: Layout.gap) {
            TrackRow(model: model, layout: layout)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("root")).minY } action: { trackTop = $0 }
            SequencerRow(model: model)
            KeyboardPanel(model: model, layout: layout)
        }
        .background(theme.bg)
    }

    /// Центр: левая колонка | сетка ручек | правая колонка | измеритель; с PATTERNS — сетка паттернов во всю ширину;
    /// с EQ и окном модуля мастера — до края миниатюр страниц, справа измеритель. Ветки — AnyView (S14: вложенные if
    /// давали огромный тип и много кода у компилятора; состояние внутри ветки сохраняется — тип ветки тот же).
    private func center(_ layout: Layout) -> AnyView {
        if model.padSoloPanel { return AnyView(WithMeter(model: model) { MixerWindow(model: model, layout: layout) }) }
        if model.browser != nil {
            // Браузер библиотеки — на месте центра (как EQ), справа измеритель.
            return AnyView(WithMeter(model: model) { LibraryBrowser(model: model) })
        }
        if model.rollView { return AnyView(RollWindow(model: model, layout: layout)) }
        if model.patternView { return AnyView(PatternGrid(model: model, layout: layout)) }
        if model.eqView { return AnyView(WithMeter(model: model) { EqView(model: model, layout: layout) }) }
        if model.channel == .master, let m = model.masterWin {
            // Окно модуля мастера — на месте центра (как EQ), справа измеритель; вне MST скрыто, но не закрыто (17.11).
            return AnyView(WithMeter(model: model) { MasterWindowView(model: model, module: m) })
        }
        if model.editorOpen {
            // Редактор сэмпла — на месте центра (окно сэмпла, сетка ручек, правая колонка), справа измеритель.
            return AnyView(WithMeter(model: model) { SampleEditor(model: model) })
        }
        if model.channel == .mix && model.mixerOpen {
            // Окно микшера при MIX (16.11): фейдеры над дорожками, справа измеритель — фейдер мастера.
            return AnyView(WithMeter(model: model) { MixerWindow(model: model, layout: layout) })
        }
        return AnyView(MainCenter(model: model))
    }

    /// Аранжировщик: измеритель с регулятором — на месте и размера измерителя окна дорожки (решение пользователя: вниз
    /// не тянется); под ним, в колонке справа от дорожек, — кнопки EXPANDED и COMPACT (при FIX) и под ними карандаш
    /// (только с AUTO). Место под измерителем свободно, пока STEPS выключена (с STEPS там строка дорожек).
    @ViewBuilder
    private func arrangeMeter(_ screenH: CGFloat) -> some View {
        let f: CGRect = model.meterFrame
        if model.arrangeView && !model.rollView && f != .zero {
            // С KNOBS измеритель — свой, в окне ручек; кнопки под ним остаются.
            if !model.arrKnobs {
                MeterColumn(model: model).fixedFrame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY)
            }
            if model.project.arrange.hideSteps {
                // Три места одной высоты — от низа измерителя до линии Layout.bottomGuard над низом экрана (решения
                // пользователя: ниже — скругление экрана, кнопок там нет; кнопки — на всю высоту, измеритель не сдвигается).
                let top: CGFloat = f.maxY + Layout.gap
                let free: CGFloat = screenH - RootView.padBottom - Layout.bottomGuard - top
                let h: CGFloat = max(30, (free - 2 * Layout.gap) / 3)
                ArrSideButtons(model: model, width: f.width, height: h)
                    .offset(x: f.minX, y: top)
            }
        }
    }

    @ViewBuilder
    private var overlays: some View {
        if menuOpen {
            // Тап мимо меню закрывает его.
            Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { menuOpen = false }
            AnyView(MainMenu(model: model, isOpen: $menuOpen, height: max(240, trackTop - RootView.menuTop - Layout.gap))
                .padding(.top, RootView.menuTop).padding(.leading, 12))
        }
        if let menu = model.pageMenu {
            AnyView(pageMenu(menu))
        }
        if let m = model.soundMenu {
            AnyView(soundMenu(m))
        }
        if let m = model.eqMenu {
            AnyView(EqBandMenu(model: model, state: m))
        }
        if let f = model.eqMsMenu {
            AnyView(EqMsMenu(model: model, anchor: f))
        }
        if let f = model.translationMenu {
            AnyView(TranslationMenu(model: model, anchor: f))
        }
        if let f = model.eqDynMenu {
            AnyView(EqDynMenu(model: model, anchor: f))
        }
        if let m = model.eqPresetMenu {
            AnyView(EqPresetsMenu(model: model, state: m))
        }
        if let m = model.masterMenu {
            AnyView(MasterMenuView(model: model, state: m))
        }
        if let f = model.sampleRec.menu {
            AnyView(RecSourceMenu(model: model, anchor: f, bottom: trackTop))
        }
    }
}

extension RootView {
    /// Меню звука — на месте левой колонки; тап мимо — закрыть.
    func soundMenu(_ m: SoundMenuState) -> some View {
        let r: CGRect = model.leftFrame
        return layerStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture { model.soundMenu = nil }
            SoundMenu(model: model, state: m)
                .fixedFrame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
        }
    }

    /// Меню страницы — под её миниатюрой, по рамке колонки миниатюр (как меню звука — по левой колонке); тап мимо — закрыть.
    func pageMenu(_ menu: PageMenuState) -> some View {
        let r: CGRect = model.pagesFrame
        // Помещается под страницей — верх на нижней линии её обводки (на 2 px выше следующей миниатюры); не помещается —
        // от верха колонки и на 4 px выше (над обводкой с её линией): меню закрывает обводку целиком, а не встаёт
        // на её середину.
        let below: CGFloat = menu.y - 2
        let dy: CGFloat = below + PageMenu.height <= menu.maxY + 4 ? below : -4
        let x: CGFloat = r.midX - PageMenu.width / 2
        return layerStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture { model.pageMenu = nil }
            PageMenu(model: model, page: menu.page) { model.pageMenu = nil }
                .offset(x: x, y: r.minY + dy)
        }
    }
}

/// Пункт бутерброда.
enum MenuPage {
    case main
    case projects
    case settings
    case midi
    case sync
    /// PROJECTS → EXPORT SONG.
    case song
}

/// Меню бутерброда: разделы PROJECT (PROJECTS) и APP (SETTINGS; DIAGNOSTICS убран 8.11 — объём сборки,
/// решение пользователя) — у каждого подзаголовок,
/// между ними черта; CONTROLLERS — MIDI (S13a) и SYNC (S13e). Меню и подменю одного размера: по ширине — от левого края
/// бутерброда до правого края поля SCALE, по высоте — до строки дорожек.
struct MainMenu: View {
    static let width: CGFloat = Layout.leftColumn + Layout.gap + Layout.topButton
    let model: AppModel
    @Binding var isOpen: Bool
    let height: CGFloat
    @State private var page: MenuPage = .main

    /// Возврат из окна MIDI MAP — сразу меню MIDI.
    private func reopen() {
        guard model.midiLearn.reopenMenu else { return }
        model.midiLearn.reopenMenu = false
        page = .midi
    }

    var body: some View {
        content
            .padding(12)
            .fixedFrame(width: MainMenu.width, height: height, alignment: .topLeading)
            .menuBox(shadow: false)
            .onAppear { reopen() }
    }

    private var content: AnyView {
        switch page {
        case .projects:
            return AnyView(ProjectsPage(model: model, back: { page = .main }, close: { isOpen = false }, song: { page = .song }))
        case .song:
            return AnyView(SongExportPage(model: model, back: { page = .projects }))
        case .settings:
            return AnyView(SettingsPage(model: model, back: { page = .main }))
        case .midi:
            return AnyView(MidiMenuPage(model: model, back: { page = .main }, close: { isOpen = false }))
        case .sync:
            return AnyView(SyncMenuPage(model: model, back: { page = .main }))
        case .main:
            return AnyView(MenuScroll { mainItems })
        }
    }

    private var mainItems: some View {
        verticalStack(alignment: .leading, spacing: 6) {
            MenuHead(title: "PROJECT")
            MenuItem(title: "PROJECTS") { page = .projects }
            Divider().overlay(theme.line).padding(.vertical, 8)
            MenuHead(title: "APP")
            MenuItem(title: "SETTINGS") { page = .settings }
            Divider().overlay(theme.line).padding(.vertical, 8)
            MenuHead(title: "CONTROLLERS")
            MenuItem(title: "MIDI") { page = .midi }
            MenuItem(title: "SYNC") { page = .sync }
        }
        .padding(.top, 4)
        .padding(.trailing, 6)
    }
}

/// Окно на месте центра и справа измеритель (браузер, EQ, окно модуля мастера, редактор сэмпла).
struct WithMeter: View {
    let model: AppModel
    let content: AnyView

    init<Content: View>(model: AppModel, @ViewBuilder content: () -> Content) {
        self.model = model
        self.content = AnyView(content())
    }

    var body: some View {
        horizontalStack(spacing: Layout.gap) {
            content
            MeterColumn(model: model)
        }
    }
}

/// Обычный центр: левая колонка | сетка ручек | правая колонка | измеритель (его рамка — для аранжировщика).
struct MainCenter: View {
    let model: AppModel

    var body: some View {
        horizontalStack(spacing: Layout.gap) {
            LeftColumn(model: model).fixedFrame(width: Layout.leftColumn)
            KnobGrid(model: model)
            RightColumn(model: model).fixedFrame(width: Layout.leftColumn)
            MeterColumn(model: model)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { model.meterFrame = $0 }
        }
    }
}
