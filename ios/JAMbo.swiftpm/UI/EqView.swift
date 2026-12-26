import Core
import SwiftUI

/// Какое значение полосы вводят числом (двойной тап по FREQ, GAIN, Q).
enum EqInput: Equatable {
    case freq, gain, q, thr, range
    /// Имя нового пресета EQ (SAVE) и новое имя пресета k (RENAME).
    case save
    case rename(Int)
}

/// EQ на месте центра (кнопка EQ): вверху строка полей ровной сеткой со строкой дорожек, под ней поле EQ.
struct EqView: View {
    let model: AppModel
    let layout: Layout
    @State private var plotFrame: CGRect = .zero
    @State private var input: EqInput? = nil
    @State private var inputBand: Int = -1
    @State private var text: String = ""
    @State private var clash: NameClash? = nil

    var body: some View {
        // Поле EQ — AnyView: цепочка модификаторов ниже оборачивает маленький тип (S14, память сборки).
        AnyView(eqMain)
        // Другой канал — выбор полосы сбрасывается, точки съёма спектров — на новый канал.
        .onChange(of: model.eqShownChannel) { _, _ in
            model.eqBand = -1
            model.eqCompareMenu = false
            model.eqMsMenu = nil
            model.translationMenu = nil
            model.eqDynMenu = nil
            model.eqPresetMenu = nil
            model.syncSpectra()
        }
        // Ввод числом из меню DYN (THRESHOLD, RANGE).
        .onChange(of: model.eqInputAsk) { _, f in
            if let field = f {
                model.eqInputAsk = nil
                openInput(field)
            }
        }
        .onAppear { model.syncSpectra() }
        .onDisappear { model.syncSpectra() }
        .inputAlert(inputTitle, shown: inputShown, text: $text, keyboard: isName ? .default : .numbersAndPunctuation) { enter() }
        .modifier(PhonesFiles(model: model))
        .modifier(NameClashAlert(clash: $clash, overwrite: { k in
            model.saveEqPreset(name: text, over: k)
        }, again: { c in
            if let k = c.renaming {
                input = .rename(k)
                text = c.name
            } else {
                input = .save
                text = model.eqBook.nextName()
            }
        }))
    }

    /// Строка полей и поле EQ; меню COMPARE — поверх, раскладку не меняет: помещается в поле EQ (кнопки ужимаются).
    private var eqMain: some View {
        verticalStack(spacing: Layout.barGap) {
            // Сверху: BYPASS окна коррекции выше строки (на две строки) — растёт вниз, строка не сдвигается.
            EqBar(model: model, layout: layout, plotFrame: plotFrame) { field in openInput(field) }
                .fixedFrame(height: model.barH, alignment: .top)
            // Окно коррекции наушников: строки Headphone Monitor.
            if model.phonesShown { MonitorBar(model: model) }
            EqPlot(model: model)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { plotFrame = $0 }
        }
        .overlay(alignment: .topLeading) {
            if model.eqCompareMenu {
                EqCompareMenu(model: model, width: 2 * layout.step + Layout.gap, height: plotFrame.height)
            }
        }
    }

    /// Ввод имени пресета (не числа).
    private var isName: Bool {
        switch input {
        case .save, .rename: return true
        default: return false
        }
    }

    private var inputShown: Binding<Bool> {
        Binding(get: { input != nil }, set: { if !$0 { input = nil } })
    }

    private var inputTitle: String {
        switch input {
        case .freq: return "FREQ (Hz, 1.5k — kHz)"
        case .gain: return "GAIN (dB)"
        case .q: return "Q"
        case .thr: return "THRESHOLD (dB)"
        case .range: return "RANGE (dB)"
        case .save: return "SAVE EQ PRESET"
        case .rename: return "RENAME EQ PRESET"
        case nil: return ""
        }
    }

    private func openInput(_ field: EqInput) {
        switch field {
        case .save:
            text = model.eqBook.nextName()
            input = field
            return
        case .rename(let k):
            let list: [EqPreset] = model.eqBook.list
            text = k < list.count ? list[k].name : ""
            input = field
            return
        default:
            break
        }
        guard let b = model.selectedBand else { return }
        if field == .gain && !EqSpec.hasGain(b.type) { return }
        inputBand = model.eqBand
        switch field {
        case .freq: text = "\(Int(b.freq.rounded()))"
        case .gain: text = String(format: "%.1f", b.gain)
        case .q: text = String(format: "%.2f", b.q)
        case .thr: text = String(format: "%.1f", b.thr)
        case .range: text = String(format: "%.1f", b.range)
        case .save, .rename: break
        }
        input = field
    }

    private func enter() {
        let k: Int = inputBand
        switch input {
        case .freq:
            if let v = EqFormat.parseFreq(text) { model.setEqBand(k, freq: v) }
        case .gain:
            if let v = EqFormat.parseNum(text) { model.setEqBand(k, gain: v) }
        case .q:
            if let v = EqFormat.parseNum(text), v > 0 { model.setEqBand(k, q: v) }
        case .thr:
            if let v = EqFormat.parseNum(text) { model.setEqDynParams(k, thr: v) }
        case .range:
            if let v = EqFormat.parseNum(text) { model.setEqDynParams(k, range: v) }
        case .save:
            if let k = model.eqBook.index(named: text) {
                input = nil
                clash = NameClash(name: text, existing: k, renaming: nil)
                return
            }
            model.saveEqPreset(name: text)
        case .rename(let i):
            if model.eqBook.index(named: text, except: i) != nil {
                input = nil
                clash = NameClash(name: text, existing: -1, renaming: i)
                return
            }
            model.renameEqPreset(i, to: text)
        case nil:
            break
        }
        input = nil
    }
}

/// Место столбца строки EQ.
struct EqSlot {
    let x: CGFloat
    let w: CGFloat
}

/// Строка EQ: имя канала под бутербродом, TYPE, FREQ, GAIN, Q, STEREO, DYN, LISTEN, PRESETS, BYPASS (решения
/// пользователя): TYPE — с левого края поля BPM, TYPE…Q — равные, правый край Q — по
/// правому краю UNDO с привязкой разделителя к сетке графика; LISTEN, PRESETS, BYPASS — по кнопкам EQ, PATTERNS,
/// ARRANGE верхней панели; STEREO и DYN —
/// поровну между Q и LISTEN. Пока рамки верхней панели неизвестны — 9 равных столбцов до правого края.
struct EqBar: View {
    let model: AppModel
    let layout: Layout
    let plotFrame: CGRect
    let input: (EqInput) -> Void
    @State private var presetsFrame: CGRect = .zero
    /// Ширина строки (поля EQ): столбцы тянутся до её правого края.
    @State private var width: CGFloat = 0
    /// Левый край строки («root»).
    @State private var barX: CGFloat = 0

    var body: some View {
        let slots = EqBar.slots(width: width, barX: barX, top: model.topFrames,
                               phones: model.phonesShown, plotFrame: plotFrame)
        return layerStack(alignment: .topLeading) {
            name.fixedFrame(width: EqBar.nameWidth, height: model.barH)
            if !model.phonesShown {
                Rectangle().fill(theme.line)
                    .fixedFrame(width: 1, height: max(0, model.barH - 16))
                    .offset(x: slots[4].x - Layout.gap / 2 - 0.5, y: 8)
                    .allowsHitTesting(false)
            }
            ForEach(0..<EqBar.columns, id: \.self) { i in
                item(i).fixedFrame(width: slots[i].w, height: itemHeight(i)).offset(x: slots[i].x)
            }
        }
        .flexibleFrame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { r in
            width = r.width
            barX = r.minX
        }
    }

    /// Места столбцов (x от левого края строки, ширина).
    /// phones — окно коррекции: выбор кривой (PHONE | CORRECT) шире, CORRECTION уже (решение пользователя).
    static func slots(width: CGFloat, barX: CGFloat, top: TopFrames, phones: Bool = false,
                      plotFrame: CGRect = .zero) -> [EqSlot] {
        let g: CGFloat = Layout.gap
        let x0: CGFloat = EqBar.nameWidth + g
        guard top.ready else {
            let col: CGFloat = EqBar.column(width)
            return (0..<EqBar.columns).map { EqSlot(x: EqBar.left($0, col), w: col) }
        }
        var out: [EqSlot] = []
        // TYPE…Q: четыре равных до разделителя возле правого края UNDO.
        let undoRight = top.undo.maxX - barX
        let listen = top.eq.minX - barX
        var qRight = undoRight
        if !phones, plotFrame.width > 0 {
            let graph = EqGeometry(size: plotFrame.size, low: EqGeometry.viewLow)
            let idealX = top.undo.maxX + g / 2 - plotFrame.minX
            let nearest = EqGeometry.gridFrequencies.min {
                abs(graph.gridX($0) - idealX) < abs(graph.gridX($1) - idealX)
            }
            if let nearest {
                let aligned = plotFrame.minX + graph.gridX(nearest) - barX - g / 2
                if aligned > x0 + 3 * g, aligned < listen - 3 * g { qRight = aligned }
            }
        }
        let w4: CGFloat = max(0, (qRight - x0 - 3 * g) / 4)
        for i in 0..<4 { out.append(EqSlot(x: x0 + CGFloat(i) * (w4 + g), w: w4)) }
        // STEREO и DYN — поровну до LISTEN.
        let w2: CGFloat = max(0, (listen - qRight - 3 * g) / 2)
        let wa: CGFloat = phones ? w2 * 1.3 : w2
        out.append(EqSlot(x: qRight + g, w: wa))
        out.append(EqSlot(x: qRight + 2 * g + wa, w: 2 * w2 - wa))
        // LISTEN, PRESETS, BYPASS — под EQ, PATTERNS, ARRANGE.
        for r in [top.eq, top.patterns, top.arrange] { out.append(EqSlot(x: r.minX - barX, w: r.width)) }
        return out
    }

    /// Столбцов в строке (с LISTEN — 9; прежде 8).
    static let columns = 9

    /// Ширина столбца: столбцы от имени канала до правого края строки (решение пользователя: справа без пустого
    /// места; прежде — по столбцам 8 дорожек).
    static func column(_ width: CGFloat) -> CGFloat {
        let x0: CGFloat = EqBar.nameWidth + Layout.gap
        let gaps: CGFloat = CGFloat(EqBar.columns - 1) * Layout.gap
        let free: CGFloat = width - x0 - gaps
        return max(0, free / CGFloat(EqBar.columns))
    }

    /// Имя канала — под бутербродом верхней панели (его ширина).
    static let nameWidth: CGFloat = 52

    /// Левый край столбца i: TYPE — с левого края поля BPM (решение пользователя), дальше — шагом столбцов.
    static func left(_ i: Int, _ column: CGFloat) -> CGFloat {
        let col: CGFloat = column + Layout.gap
        let x0: CGFloat = EqBar.nameWidth + Layout.gap
        return x0 + CGFloat(i) * col
    }

    /// Имя канала: тап — у дорожки меню дорожек для сравнения, у мастера — окно коррекции наушников (CORRECT, 15.11;
    /// прежде CORRECT EQ; не CORRECTION — так называется поле силы коррекции) и обратно.
    private var name: some View {
        let phones: Bool = model.phonesShown
        let lit: Bool = phones || model.eqCompareShown != nil
        return Text(phones ? "CORRECT" : "\(model.eqTargetName)\nEQ")
            .font(.system(size: 11)).tracking(0.9)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .foregroundStyle(lit ? theme.text : theme.dim)
            .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity)
            .rectangularHitArea()
            .onTapGesture { model.eqNameTapped() }
    }

    /// Столбец строки EQ — AnyView (S14: девять веток switch давали глубоко вложенный тип и много кода у компилятора).
    private func item(_ i: Int) -> AnyView {
        let b: EqBand? = model.selectedBand
        let phones: Bool = model.phonesShown
        switch i {
        case 0: return AnyView(numericField(.freq, b))
        case 1: return AnyView(numericField(.gain, b))
        case 2: return AnyView(numericField(.q, b))
        case 3: return AnyView(typeField(b))
        // У коррекции наушников вместо M/S, DYN и LISTEN — блок коррекции: PHONE CURVE и CORRECT CURVE, CORRECTION, LEVEL.
        case 4: return phones ? AnyView(CurveSwitch(model: model)) : AnyView(msField(b))
        case 5: return phones ? MonitorBar.field(model, 1) : AnyView(dynField(b))
        case 6: return phones ? AnyView(MonitorLevel(model: model)) : AnyView(EqListenButton(model: model, enabled: true))
        case 7: return AnyView(presetsButton)
        // У коррекции наушников BYPASS — на две строки (EQ и MONITOR), из двух половин (MonitorBypass).
        default:
            let m: AppModel = model
            if phones { return AnyView(MonitorBypass(model: m)) }
            return AnyView(EqTool(title: "BYPASS", enabled: true, active: !m.eqTarget.on) { m.toggleEqBypass() })
        }
    }

    /// Высота столбца: BYPASS окна коррекции — на строку EQ и строку MONITOR под ней.
    private func itemHeight(_ i: Int) -> CGFloat {
        let h: CGFloat = model.barH
        return i == EqBar.columns - 1 && model.phonesShown ? 2 * h + Layout.barGap : h
    }

    /// PRESETS: меню пресетов EQ под кнопкой (горит, пока открыто).
    private var presetsButton: some View {
        EqTool(title: "PRESETS", enabled: true, active: model.eqPresetMenu != nil) {
            model.eqPresetMenu = model.eqPresetMenu == nil ? EqPresetMenuState(anchor: presetsFrame, bottom: plotFrame.maxY) : nil
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { presetsFrame = $0 }
    }

    // Значения полей в пунктах движения пальца и обратно.
    static func typeIndex(_ b: EqBand?, _ order: [Int]) -> Double {
        let t: Int = b?.type ?? 0
        let i: Int = order.firstIndex(of: t) ?? 0
        return -Double(i)
    }

    static func typeAt(_ v: Double, _ order: [Int]) -> Int {
        let n: Int = order.count
        let i: Int = -Int(v)
        let j: Int = ((i % n) + n) % n
        return order[j]
    }

    static func freqUnits(_ b: EqBand?) -> Double {
        let f: Double = b?.freq ?? 1000
        let oct: Double = log2(f / EqSpec.freqMin)
        return (oct * 24).rounded()
    }

    static func freqOf(_ v: Double) -> Double {
        let oct: Double = v / 24
        return EqSpec.freqMin * pow(2, oct)
    }

    static func gainUnits(_ b: EqBand?) -> Double {
        let g: Double = b?.gain ?? 0
        return (g * 10).rounded()
    }

    static func qUnits(_ b: EqBand?) -> Double {
        let q: Double = b?.q ?? 1
        let oct: Double = log2(q)
        return (oct * 12).rounded()
    }

    static func qOf(_ v: Double) -> Double {
        let oct: Double = v / 12
        return pow(2, oct)
    }

    /// TYPE: палец вниз — следующий тип по порядку меню; тап — меню полосы.
    private func typeField(_ b: EqBand?) -> EqField {
        let k: Int = model.eqBand
        return EqField(label: "TYPE", value: b.map { EqFormat.type($0) } ?? "—", enabled: b != nil, pxPerUnit: 30,
                       get: { EqBar.typeIndex(model.selectedBand, model.eqTypeOrder) },
                       set: { v in model.setEqType(k, EqBar.typeAt(v, model.eqTypeOrder)) },
                       tap: { f in
                           model.eqMenu = EqMenuState(band: k, anchor: CGPoint(x: f.midX, y: f.maxY), bounds: plotFrame)
                       },
                       model: model, midiParam: .type)
    }

    /// Три поля с числовым вводом используют одну цепочку действий и один тип EqField.
    private func numericField(_ field: EqInput, _ b: EqBand?) -> EqField {
        let k = model.eqBand
        let label: String
        let value: String
        let enabled: Bool
        let px: CGFloat
        let midiParam: EqMidiParam
        switch field {
        case .freq:
            midiParam = .freq
            label = "FREQ"
            value = b.map { String(format: "%.1f Hz", $0.freq) } ?? "—"
            enabled = b != nil
            px = 2
        case .gain:
            midiParam = .gain
            label = "GAIN"
            enabled = b.map { EqSpec.hasGain($0.type) } ?? false
            value = enabled ? EqFormat.gain(b?.gain ?? 0) : "—"
            px = 1
        default:
            midiParam = .q
            label = "Q"
            value = b.map { String(format: "%.2f", $0.q) } ?? "—"
            enabled = b != nil
            px = 3
        }
        return EqField(label: label, value: value, enabled: enabled, pxPerUnit: px,
                       get: {
                           let selected = model.selectedBand
                           switch field {
                           case .freq: return EqBar.freqUnits(selected)
                           case .gain: return EqBar.gainUnits(selected)
                           default: return EqBar.qUnits(selected)
                           }
                       },
                       set: { v in
                           switch field {
                           case .freq: model.setEqBand(k, freq: EqBar.freqOf(v))
                           case .gain: model.setEqBand(k, gain: v / 10)
                           default: model.setEqBand(k, q: EqBar.qOf(v))
                           }
                       },
                       double: { input(field) }, moveTol: field == .freq ? 14 : 10, model: model, midiParam: midiParam)
    }

    /// M/S: палец вниз — следующий режим (30 px на режим), тап — меню STEREO / MID / SIDE.
    private func msField(_ b: EqBand?) -> EqField {
        let k: Int = model.eqBand
        return EqField(label: "M/S", value: b.map { EqFormat.ms($0) } ?? "—", enabled: b != nil, pxPerUnit: 30,
                       get: { -Double(model.selectedBand?.ms ?? 0) },
                       set: { v in
                           let i: Int = -Int(v)
                           model.setEqMs(k, ((i % 3) + 3) % 3)
                       },
                       tap: { f in model.eqMsMenu = f },
                       model: model, midiParam: .ms)
    }

    /// DYN: только тап — меню источника с THRESHOLD и RANGE; у cut и notch — «—».
    private func dynField(_ b: EqBand?) -> EqField {
        let has: Bool = b.map { EqSpec.hasGain($0.type) } ?? false
        return EqField(label: "DYN", value: b.map { model.eqDynName($0) } ?? "—", enabled: has, pxPerUnit: 100000,
                       tap: { f in
                           model.eqDynShift = .zero
                           model.eqDynMenu = f
                       }, model: model, midiParam: .dyn)
    }
}

/// Поле строки EQ: подпись над значением; палец вверх-вниз — pxPerUnit на пункт (одна запись UNDO на жест), тап,
/// двойной тап без движения (до moveTol px) — ввод числом (решение пользователя; прежде — удержание 0,5 с);
/// выключенное — серое, касаний нет.
struct EqField: View {
    let label: String
    let value: String
    var enabled: Bool = true
    var pxPerUnit: CGFloat = 10
    var get: () -> Double = { 0 }
    var set: (Double) -> Void = { _ in }
    var tap: ((CGRect) -> Void)? = nil
    var double: (() -> Void)? = nil
    var moveTol: CGFloat = 10
    let model: AppModel
    var midiParam: EqMidiParam? = nil
    @State private var start: Double? = nil
    @State private var moved: Bool = false
    @State private var lastTap: Date = .distantPast
    @State private var frame: CGRect = .zero

    private var learnTarget: MidiTarget? {
        guard model.midiLearn.on, !model.phonesShown, let midiParam else { return nil }
        return .eq(EqMidiTarget(midiParam))
    }

    var body: some View {
        verticalStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 9)).tracking(0.8).foregroundStyle(theme.dim)
            Text(value).font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(enabled ? theme.text : theme.off)
        }
        .padding(.horizontal, 12)
        .tile(start != nil ? theme.panel2 : theme.panel, alignment: .leading)
        .rectangularHitArea()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { frame = $0 }
        .gesture(drag, including: enabled && learnTarget == nil ? .all : .none)
        .overlay {
            if let target = learnTarget {
                let face = MidiMark(model: model, targets: [target]).rectangularHitArea()
                if midiParam == .dyn {
                    let hold = LongPressGesture(minimumDuration: 0.4).onEnded { _ in tap?(frame) }
                    face.gesture(hold.exclusively(before: TapGesture().onEnded { model.learnTap(target) }))
                } else {
                    face.onTapGesture { model.learnTap(target) }
                }
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                if start == nil { begin() }
                let dy: CGFloat = g.translation.height
                if !moved && abs(dy) > moveTol { moved = true }
                if moved, let s = start { set(s + (-dy / pxPerUnit).rounded()) }
            }
            .onEnded { _ in
                model.endGesture()
                start = nil
                if !moved { tapped() }
            }
    }

    private func begin() {
        start = get()
        moved = false
        model.beginGesture()
    }

    /// Тап; второй тап подряд (быстрее EqPlot.doubleTap) — двойной.
    private func tapped() {
        let now = Date()
        if let d = double, now.timeIntervalSince(lastTap) < EqPlot.doubleTap {
            lastTap = .distantPast
            d()
            return
        }
        lastTap = now
        tap?(frame)
    }
}

/// Кнопка строки EQ (PRESETS, BYPASS): горит, когда active; выключенная — серая.
struct EqTool: View {
    let title: String
    let enabled: Bool
    let active: Bool
    let action: () -> Void

    var body: some View {
        let fg: Color = !enabled ? theme.off : (active ? theme.onAccent : theme.text)
        return Text(title)
            .font(.system(size: 12, weight: .bold)).tracking(0.8)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(fg)
            .tile(active ? theme.accent : theme.panel2)
            .rectangularHitArea()
            .onTapGesture { if enabled { action() } }
    }
}

/// LISTEN — тап включает и выключает (решение пользователя): пока включена (горит жёлтым), канал звучит только в
/// области выбранной полосы; тап по другой точке — слушается она (точку можно тянуть).
struct EqListenButton: View {
    let model: AppModel
    let enabled: Bool

    var body: some View {
        let active: Bool = model.eqListenHeld && enabled
        let fg: Color = !enabled ? theme.off : (active ? theme.onAccent : theme.text)
        return Text("LISTEN")
            .font(.system(size: 12, weight: .bold)).tracking(0.8)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(fg)
            .tile(active ? theme.accent : theme.panel2)
            .rectangularHitArea()
            .onTapGesture {
                guard enabled else { return }
                if model.eqListenHeld { model.stopEqListen() } else { model.startEqListen() }
            }
    }
}

/// Меню полосы: типы (порядок меню), крутизна среза (только у cut), ON/OFF (вкл./выкл. полосы — решение
/// пользователя), DELETE (красная). Внутри поля EQ у точки или под
/// полем TYPE; тап мимо — закрыть.
struct EqBandMenu: View {
    static let width: CGFloat = 390
    /// Типы — 2 ряда по 44, крутизна 44, ON/OFF и DELETE 44, зазоры 4, поля 12.
    static let height: CGFloat = 200
    let model: AppModel
    let state: EqMenuState

    var body: some View {
        let r: CGRect = state.bounds
        let w: CGFloat = EqBandMenu.width
        let h: CGFloat = EqBandMenu.height
        let left: CGFloat = state.anchor.x - w / 2
        let maxX: CGFloat = r.maxX - w - 8
        let x: CGFloat = min(max(r.minX + 8, left), maxX)
        let bottom: CGFloat = state.anchor.y + 8 + h
        let below: Bool = bottom <= r.maxY - 8
        let above: CGFloat = max(r.minY + 8, state.anchor.y - 8 - h)
        let y: CGFloat = below ? state.anchor.y + 8 : above
        return layerStack(alignment: .topLeading) {
            Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { model.eqMenu = nil }
            content
                .padding(6)
                .fixedFrame(width: w)
                .menuBox()
                .offset(x: x, y: y)
        }
    }

    @ViewBuilder
    private var content: some View {
        let b: EqBand? = model.eqTarget.band(state.band)
        let cut: Bool = b.map { EqSpec.isCut($0.type) } ?? false
        let type: Int = b?.type ?? -1
        let slope: Int = b?.slope ?? -1
        let cols: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)
        let off: Bool = !(b?.on ?? true)
        verticalStack(spacing: 4) {
            // Типы и крутизна — отдельными сетками: id пунктов в одной сетке не повторяются.
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(model.eqTypeOrder, id: \.self) { t in
                    MenuItem(title: EqSpec.types[t].uppercased(), current: type == t) { pick { model.setEqType(state.band, t) } }
                        .fixedFrame(height: 44)
                }
            }
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(0..<EqSpec.slopes.count, id: \.self) { s in
                    let on: Bool = cut && slope == s
                    MenuItem(title: "\(EqSpec.slopes[s]) dB/oct", enabled: cut, current: on) {
                        pick { model.setEqSlope(state.band, s) }
                    }
                    .fixedFrame(height: 44)
                }
            }
            horizontalStack(spacing: 4) {
                MenuItem(title: off ? "ON" : "OFF") { pick { model.toggleEqBand(state.band) } }.fixedFrame(height: 44)
                MenuItem(title: "DELETE", red: true) { pick { model.deleteEqBand(state.band) } }.fixedFrame(height: 44)
            }
        }
    }

    private func pick(_ act: () -> Void) {
        act()
        model.eqMenu = nil
    }
}

/// Меню STEREO / MID / SIDE (тап по M/S): под полем, один столбец; тап мимо — закрыть.
struct EqMsMenu: View {
    static let width: CGFloat = 200
    let model: AppModel
    let anchor: CGRect

    var body: some View {
        let ms: Int = model.selectedBand?.ms ?? -1
        let k: Int = model.eqBand
        return layerStack(alignment: .topLeading) {
            Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { model.eqMsMenu = nil }
            verticalStack(alignment: .leading, spacing: 6) {
                Text("CHANNEL").font(.system(size: 12, weight: .bold)).tracking(1.2).foregroundStyle(theme.text)
                ForEach(0..<EqSpec.msModes.count, id: \.self) { i in
                    MenuItem(title: EqSpec.msModes[i], current: ms == i) {
                        model.setEqMs(k, i)
                        model.eqMsMenu = nil
                    }
                    .fixedFrame(height: 44)
                }
            }
            .padding(8)
            .fixedFrame(width: EqMsMenu.width)
            .menuBox()
            .offset(x: anchor.minX, y: anchor.maxY + 4)
        }
    }
}
