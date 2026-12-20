import Core
import SwiftUI

/// Сетка ручек 4×4: палец вверх-вниз (240 px — весь ход), мультитач. С зажатым шагом — p-lock (жёлтый),
/// двойной тап с зажатым шагом — снять p-lock, без шага — сброс к своему значению по умолчанию (уже на нём — к
/// заводскому), SHIFT + удержание — запомнить значение по умолчанию, SHIFT + двойной тап — снять все p-lock дорожки.
/// MST: параметры мастера (без p-lock). MIX: громкости дорожек (с зажатым шагом — p-lock на шагах MIX); справа от
/// ручки — M, S, ● (стем — S11); двойной тап — меню дорожки (по серой — ADD TRACK), с зажатым шагом — снять p-lock;
/// удержание ручки 0,5 с без движения и протягивание — перестановка дорожек.
struct KnobGrid: View {
    let model: AppModel
    @State private var turns: [SpatialEventCollection.Event.ID: KnobTurn] = [:]
    @State private var lastTap: [Int: KnobTap] = [:]
    @State private var lift: TrackLift? = nil
    @State private var gridSize: CGSize = .zero

    static let travel: CGFloat = 240
    static let dead: CGFloat = 4
    static let spacing: CGFloat = 2

    var body: some View {
        measuredView { geo in
            layerStack(alignment: .topLeading) {
                cells(geo.size)
                    .rectangularHitArea()
                    .gesture(touches(size: geo.size))
                TrackMenus(model: model, size: geo.size)
            }
        }
    }

    private func cells(_ size: CGSize) -> some View {
        let mix: Bool = model.channel == .mix
        return verticalStack(spacing: KnobGrid.spacing) {
            ForEach(0..<4, id: \.self) { row in
                horizontalStack(spacing: KnobGrid.spacing) {
                    ForEach(0..<4, id: \.self) { col in
                        let k: Int = row * 4 + col
                        if mix {
                            MixCell(model: model, slot: k)
                                .midiMarks(model, [model.midiLearn.press ? .press(k) : .knob(k)])
                                .offset(liftOffset(k, size))
                                .scaleEffect(lift?.from == k ? 1.12 : 1)
                                .zIndex(lift?.from == k ? 1 : 0)
                                .animation(.easeOut(duration: 0.15), value: lift?.to)
                        } else {
                            // Группы столбцами (SETTINGS → APPEARANCE → KNOB GROUPS): на месте (ряд, столбец) — ручка
                            // (группа = столбец, место = ряд); сама ручка и всё, что к ней привязано, — по группе.
                            let g: Int = KnobGrid.groupSlot(row, col, model.settings.knobColumns)
                            KnobCell(model: model, slot: g).midiMarks(model, [model.midiLearn.press ? .press(g) : .knob(g)])
                        }
                    }
                }
            }
        }
    }

    /// Центр ручки k (ряд за рядом).
    static func center(_ k: Int, _ size: CGSize) -> CGPoint {
        let cw: CGFloat = (size.width + spacing) / 4
        let ch: CGFloat = (size.height + spacing) / 4
        return CGPoint(x: (CGFloat(k % 4) + 0.5) * cw, y: (CGFloat(k / 4) + 0.5) * ch)
    }

    /// Перестановка: поднятая ручка — за пальцем, ручки между старым и новым местом — на место соседа.
    private func liftOffset(_ k: Int, _ size: CGSize) -> CGSize {
        guard let l = lift else { return .zero }
        if k == l.from { return CGSize(width: l.cur.x - l.start.x, height: l.cur.y - l.start.y) }
        let p: Int
        if l.from < l.to {
            p = k > l.from && k <= l.to ? k - 1 : k
        } else {
            p = k >= l.to && k < l.from ? k + 1 : k
        }
        if p == k { return .zero }
        let c = KnobGrid.center(k, size)
        let t = KnobGrid.center(p, size)
        return CGSize(width: t.x - c.x, height: t.y - c.y)
    }

    private func slot(_ p: CGPoint, size: CGSize) -> Int {
        let col: Int = min(3, max(0, Int(p.x / (size.width / 4))))
        let row: Int = min(3, max(0, Int(p.y / (size.height / 4))))
        // MIX — громкости дорожек по порядку, раскладка групп их не касается.
        if model.channel == .mix { return row * 4 + col }
        return KnobGrid.groupSlot(row, col, model.settings.knobColumns)
    }

    /// Ручка (группа·4 + место) на экранном месте (ряд, столбец): группы строками — как есть, столбцами — транспонирование.
    static func groupSlot(_ row: Int, _ col: Int, _ columns: Bool) -> Int {
        return columns ? col * 4 + row : row * 4 + col
    }

    private func touches(size: CGSize) -> some Gesture {
        SpatialEventGesture(coordinateSpace: .local)
            .onChanged { events in
                for e in events {
                    switch e.phase {
                    case .active:
                        if turns[e.id] == nil { down(e.id, at: e.location, size: size) } else { move(e.id, at: e.location) }
                    case .ended, .cancelled:
                        up(e.id)
                    @unknown default:
                        break
                    }
                }
            }
            .onEnded { events in
                for e in events { up(e.id) }
            }
    }

    private func down(_ id: SpatialEventCollection.Event.ID, at p: CGPoint, size: CGSize) {
        model.ensureAudio()
        gridSize = size
        let s: Int = slot(p, size: size)
        var turn = KnobTurn(slot: s, startY: p.y, lastY: p.y, acc: model.knobStart(s))
        turn.width = model.param(s)?.id == Params.width.id
        // MIDI LEARN: тап выбирает цель — ручку (TURN / PRESS) или кнопку M, S, ● в MIX; действие не выполняется.
        if model.midiLearn.on {
            if model.channel == .mix, let b = MixLayout.button(at: p, slot: s, size: size) {
                let names: [String] = ["MUTE", "SOLO", "ARM"]
                model.learnTap(.button("\(names[b]) \(s + 1)"))
            } else {
                model.learnKnob(s)
            }
            turn.consumed = true
            turns[id] = turn
            model.beginGesture()
            return
        }
        // MIX: кнопки M, S, ● справа от ручки — тап сразу.
        if model.channel == .mix, let b = MixLayout.button(at: p, slot: s, size: size), s < model.project.tracks.count {
            if b == 0 { model.toggleMute(s) }
            if b == 1 { model.toggleSolo(s) }
            if b == 2 { model.stemTap(s) }
            turn.consumed = true
            turns[id] = turn
            model.beginGesture()
            return
        }
        // SHIFT + тап переключает ручку. Повторный тап не снимает p-lock дорожки.
        if model.knobShift && model.isTrigConditionKnob(s) {
            lastTap[s] = nil
            model.knobShiftTap(s)
            turn.consumed = true
            turns[id] = turn
            model.beginGesture()
            return
        }
        let tap = KnobTap(time: ProcessInfo.processInfo.systemUptime, shifted: model.knobShift)
        let cyclesSubShape = tap.shifted && model.isSubLevelKnob(s)
        if !cyclesSubShape, let previous = lastTap[s], tap.pairs(with: previous) {
            lastTap[s] = nil
            // SHIFT + двойной тап снимает p-lock: синхронизацию, переключённую первым тапом, — обратно.
            if model.knobShift { model.knobShiftTap(s, undo: true) }
            if model.heldSteps.isEmpty && model.canAssign, let src = model.heldSource {
                model.clearAssign(s, lfo: src)
            } else {
                model.knobDoubleTap(s)
            }
            turn.consumed = true
        } else {
            lastTap[s] = cyclesSubShape ? nil : tap
            // SHIFT: короткий тап (при отпускании) — Dly Time и Speed LFO по темпу / свободно; удержание 1 с —
            // значение ручки — своё по умолчанию.
            if model.knobShift && model.channel != .mix {
                turn.shiftTap = true
                armSave(id, s)
            }
        }
        // С зажатой SHIFT ручки не крутятся; Pitch, Start и End сэмпла — крутятся с шагом (AppModel.setKnob).
        if model.knobShift && !model.shiftTurns(s) { turn.consumed = true }
        // Удерживаемый LFO/ENV (без зажатого шага) — степень назначения −1…+1.
        if model.heldSteps.isEmpty && model.canAssign, let src = model.heldSource,
           model.param(s)?.id != TrigCondition.id {
            turn.lfo = src
            let a = model.assign(s)
            turn.acc = a?.lfo == src ? a!.amount : 0
        }
        if model.channel != .mix {
            model.knobFingers.insert(s)
            model.knobTouch(s, true)
        }
        turns[id] = turn
        model.beginGesture()
        // С зажатым шагом ручка ставит p-lock — перестановки дорожек нет.
        if model.channel == .mix && s < model.project.tracks.count && !turn.consumed && model.heldSteps.isEmpty {
            armLift(id, s, p)
        }
    }

    /// SHIFT + удержание ручки 1 с (решение пользователя) — запомнить её значение по умолчанию (тап при отпускании тогда
    /// не считается).
    private func armSave(_ id: SpatialEventCollection.Event.ID, _ s: Int) {
        Later.run(1.0) {
            guard var t = turns[id], t.shiftTap, model.knobShift else { return }
            t.shiftTap = false
            turns[id] = t
            lastTap[s] = nil
            model.saveKnobDefault(s)
        }
    }

    /// Удержание ручки громкости 0,5 с без движения — она поднимается (перестановка дорожек).
    private func armLift(_ id: SpatialEventCollection.Event.ID, _ s: Int, _ p: CGPoint) {
        Later.run(0.5) {
            guard var t = turns[id], !t.moved, !t.consumed, lift == nil else { return }
            t.consumed = true
            turns[id] = t
            lift = TrackLift(id: id, from: s, to: s, start: p, cur: p)
        }
    }

    private func move(_ id: SpatialEventCollection.Event.ID, at p: CGPoint) {
        if var l = lift, l.id == id {
            l.cur = p
            l.to = nearestTrack(p)
            lift = l
            return
        }
        let y: CGFloat = p.y
        guard var t = turns[id], !t.consumed else { return }
        if !t.moved {
            if abs(y - t.startY) < KnobGrid.dead { return }
            t.moved = true
            // Поворот с SHIFT — не тап и не запоминание значения по умолчанию.
            t.shiftTap = false
            lastTap[t.slot] = nil
            t.lastY = y
            turns[id] = t
            return
        }
        let d: Double = Double((t.lastY - y) / KnobGrid.travel)
        t.lastY = y
        if let src = t.lfo {
            t.acc = min(1, max(-1, t.acc + d))
            turns[id] = t
            model.setAssign(t.slot, lfo: src, amount: t.acc)
            return
        }
        let width = model.param(t.slot)?.id == Params.width.id
        if width != t.width {
            model.knobTouch(t.slot, false)
            t.width = width
            t.acc = model.knobStart(t.slot)
            model.knobTouch(t.slot, true)
        }
        t.acc = min(1, max(0, t.acc + d))
        turns[id] = t
        model.setKnob(t.slot, norm: t.acc)
    }

    /// Место для дорожки — ближайшая к пальцу ручка существующей дорожки.
    private func nearestTrack(_ p: CGPoint) -> Int {
        var best = 0
        var bd = CGFloat.greatestFiniteMagnitude
        for k in 0..<min(16, model.project.tracks.count) {
            let c = KnobGrid.center(k, gridSize)
            let d: CGFloat = (c.x - p.x) * (c.x - p.x) + (c.y - p.y) * (c.y - p.y)
            if d < bd {
                bd = d
                best = k
            }
        }
        return best
    }

    private func up(_ id: SpatialEventCollection.Event.ID) {
        guard let turn = turns.removeValue(forKey: id) else { return }
        if turn.shiftTap && model.knobShift { model.knobShiftTap(turn.slot) }
        if !turns.values.contains(where: { $0.slot == turn.slot }) {
            model.knobFingers.remove(turn.slot)
            model.knobTouch(turn.slot, false)
        }
        model.endGesture()
        if let l = lift, l.id == id {
            lift = nil
            if l.to != l.from { model.moveTrack(l.from, l.to) }
        }
    }
}

/// Поднятая ручка громкости (перестановка дорожек в MIX).
struct TrackLift {
    let id: SpatialEventCollection.Event.ID
    let from: Int
    var to: Int
    let start: CGPoint
    var cur: CGPoint
}

/// A normal tap and a SHIFT tap have separate double-tap sequences on screen and over MIDI.
struct KnobTap {
    let time: Double
    let shifted: Bool

    func pairs(with previous: KnobTap) -> Bool {
        return shifted == previous.shifted && time - previous.time < 0.35
    }
}

/// Поворот ручки одним пальцем.
struct KnobTurn {
    let slot: Int
    let startY: CGFloat
    var lastY: CGFloat
    /// Накопитель положения 0…1.
    var acc: Double
    var width: Bool = false
    var moved: Bool = false
    var consumed: Bool = false
    /// Назначение источника (1–4): накопитель — степень −1…+1.
    var lfo: Int? = nil
    /// SHIFT + касание: при отпускании до 1 с — тап (по темпу / свободно).
    var shiftTap: Bool = false
}

/// Ручка сетки: с назначенным LFO/ENV — перерисовка каждый кадр, до 60 в секунду (кольцо модуляции идёт за
/// источником). KnobView — equatable: правка проекта пересчитывает все ячейки, но рисуется только ручка, у которой
/// что-то изменилось (S14c: поворот одной ручки перерисовывал все 16).
struct KnobCell: View {
    let model: AppModel
    let slot: Int

    var body: some View {
        let st: KnobState = model.knobState(slot)
        let saved: Bool = model.defaultFlash == slot
        return Group {
            if st.assign != nil {
                FrameTimeline(fps: 60) { _ in
                    KnobView(state: st, mod: model.modulatedNorm(st), saved: saved).equatable()
                }
            } else if st.autoNorm != nil {
                // Кривая аранжировки: ручка идёт за ней каждый кадр.
                FrameTimeline(fps: 60) { _ in
                    KnobView(state: model.knobState(slot), saved: saved).equatable()
                }
            } else {
                KnobView(state: st, saved: saved).equatable()
            }
        }
    }
}

/// Ручка: кольцо (серое), дуга значения (белая; у двухполярных — от центра), p-lock — жёлтая (у 4-го столбца
/// дорожки — оранжевая) дуга внутри и стрелка, значение в центре, подпись под ручкой; LFO/ENV — кольцо снаружи от значения до текущего
/// (LFO1–3 — по убыванию яркости, ENV — пунктир), пока держат источник — вся зона воздействия.
struct KnobView: View, Equatable {
    let state: KnobState
    /// Положение с модуляцией (0…1); nil — без назначения.
    var mod: Double? = nil
    /// Только что запомнено как значение по умолчанию — вместо значения SAVED (жёлтым).
    var saved: Bool = false

    /// Те же входы — та же картинка (тема — через окружение). ParamDef — по id, подписи, пределам и тексту значения.
    static func == (a: KnobView, b: KnobView) -> Bool {
        let x: KnobState = a.state
        let y: KnobState = b.state
        if x.param?.id != y.param?.id || x.param?.label != y.param?.label { return false }
        if x.param?.min != y.param?.min || x.param?.max != y.param?.max { return false }
        // Подпись значения — по своей таблице (имена дорожек у источника Duck, Dly Time по темпу и свободно).
        let tx: String? = x.param.map { $0.format(x.value) }
        let ty: String? = y.param.map { $0.format(y.value) }
        if tx != ty { return false }
        if x.value != y.value || x.norm != y.norm || x.baseNorm != y.baseNorm || x.locked != y.locked { return false }
        if x.assign != y.assign || x.heldSource != y.heldSource || x.autoNorm != y.autoNorm { return false }
        if x.srcLo != y.srcLo || x.srcHi != y.srcHi { return false }
        return a.mod == b.mod && a.saved == b.saved && x.col4 == y.col4
    }

    var body: some View {
        verticalStack(spacing: 2) {
            layerStack {
                Canvas { ctx, size in draw(ctx, size) }
                valueText
            }
            Text(state.param?.label ?? "")
                .font(.system(size: 11))
                .foregroundStyle(theme.dim)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
        .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var valueText: some View {
        var text: String = state.param.map { $0.format(state.value) } ?? ""
        if let p = state.param, let a = state.assign {
            if let h = state.heldSource, h == a.lfo {
                let pct = Int((a.amount * 100).rounded())
                // Две строки (14.11): источник (LFO1–3, ENV) и степень.
                text = (h == 4 ? "ENV" : "LFO\(h)") + "\n" + (pct > 0 ? "+" : "") + "\(pct)%"
            } else if let m = mod {
                text = p.format(p.fromNorm(m))
            }
        }
        if state.param?.id == "filter", let space = text.firstIndex(of: " ") {
            text.replaceSubrange(space...space, with: "\n")
        }
        if saved { text = "SAVED" }
        return Text(text)
            .font(.system(size: 11, weight: saved ? .bold : .regular))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .foregroundStyle(saved ? theme.accent : (state.locked ? lockColor : theme.text))
    }

    /// Цвет p-lock: жёлтый, у 4-го столбца дорожки — оранжевый.
    private var lockColor: Color { return state.col4 ? theme.gr : theme.accent }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let side: CGFloat = min(size.width, size.height)
        let k: CGFloat = side / 100
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let active: Bool = state.param != nil
        ctx.stroke(KnobView.arc(c, 36 * k, 0, 1), with: .color(active ? theme.off : theme.panel),
                   style: StrokeStyle(lineWidth: 6 * k, lineCap: .round))
        let cap = Path(ellipseIn: CGRect(x: c.x - 24 * k, y: c.y - 24 * k, width: 48 * k, height: 48 * k))
        ctx.fill(cap, with: .color(active ? theme.panel2 : theme.panel))
        guard let p = state.param else { return }
        let origin: Double = p.bipolar ? 0.5 : 0
        ctx.stroke(KnobView.arc(c, 36 * k, origin, state.baseNorm), with: .color(theme.text),
                   style: StrokeStyle(lineWidth: 6 * k, lineCap: .round))
        if state.locked {
            ctx.stroke(KnobView.arc(c, 28 * k, origin, state.norm), with: .color(lockColor),
                       style: StrokeStyle(lineWidth: 5 * k, lineCap: .round))
        }
        if let am = state.assign {
            drawMod(ctx, c, k, am)
        }
        // Кривая аранжировки — жёлтая риска снаружи кольца.
        if let an = state.autoNorm {
            let aa: Double = KnobView.angle(an)
            var tick = Path()
            tick.move(to: KnobView.polar(c, 32 * k, aa))
            tick.addLine(to: KnobView.polar(c, 42 * k, aa))
            ctx.stroke(tick, with: .color(theme.accent), style: StrokeStyle(lineWidth: 3 * k, lineCap: .round))
        }
        let a: Double = KnobView.angle(mod ?? state.norm)
        var pointer = Path()
        pointer.move(to: KnobView.polar(c, 21 * k, a))
        pointer.addLine(to: KnobView.polar(c, 28 * k, a))
        ctx.stroke(pointer, with: .color(state.locked ? lockColor : theme.text),
                   style: StrokeStyle(lineWidth: 3 * k, lineCap: .round))
    }

    /// Кольцо модуляции (r 45) от значения до текущего; зона воздействия — пока держат этот источник: по ходу источника
    /// (Polarity LFO — в одну сторону, ENV — в одну сторону, со знаком степени).
    private func drawMod(_ ctx: GraphicsContext, _ c: CGPoint, _ k: CGFloat, _ am: ModAssign) {
        let n: Double = state.norm
        if let h = state.heldSource, h == am.lfo {
            let op: Double = h == 1 ? 0.18 : (h == 2 ? 0.13 : (h == 3 ? 0.09 : 0.12))
            let e0: Double = n + am.amount * state.srcLo
            let e1: Double = n + am.amount * state.srcHi
            let lo: Double = Swift.max(0, Swift.min(e0, e1))
            let hi: Double = Swift.min(1, Swift.max(e0, e1))
            let r: Path = KnobView.arc(c, 45 * k, lo, hi)
            // Края зоны скруглены (решение пользователя).
            ctx.stroke(r, with: .color(theme.text.opacity(op)), style: StrokeStyle(lineWidth: 8 * k, lineCap: .round))
        }
        guard let m = mod else { return }
        // По порядку источников (14.11, решение пользователя): LFO1 ярче всех, LFO2 и LFO3 — по убыванию; ENV — пунктир.
        let ops: [Double] = [0.95, 0.7, 0.45, 0.85]
        let op: Double = ops[Swift.max(0, Swift.min(3, am.lfo - 1))]
        let style: StrokeStyle = am.lfo == 4
            ? StrokeStyle(lineWidth: 4 * k, lineCap: .butt, dash: [3 * k, 3 * k])
            : StrokeStyle(lineWidth: 4 * k, lineCap: .round)
        ctx.stroke(KnobView.arc(c, 45 * k, n, m), with: .color(theme.text.opacity(op)), style: style)
    }

    /// Угол положения n (0…1): от −135° до +135° (0° — вверх), в радианах для CGPoint.
    static func angle(_ n: Double) -> Double {
        return (-135 + 270 * n - 90) * Double.pi / 180
    }

    static func polar(_ c: CGPoint, _ r: CGFloat, _ a: Double) -> CGPoint {
        return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
    }

    static func arc(_ c: CGPoint, _ r: CGFloat, _ n0: Double, _ n1: Double) -> Path {
        var path = Path()
        if abs(n1 - n0) < 0.002 { return path }
        let a0: Double = angle(min(n0, n1))
        let a1: Double = angle(max(n0, n1))
        path.addArc(center: c, radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
        return path
    }
}
