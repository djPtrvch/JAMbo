import Core
import JAMboAudio
import Foundation

// MOD (удержание MOD): ручки LFO1–3 и ENV выбранной дорожки. Назначение: удерживать LFO1–3 или ENV и вращать ручку
// дорожки или FX — степень −100…+100 % (от нуля в обе стороны); на ручку — один источник; снять — удерживать ту же
// кнопку и дважды тапнуть по ручке. Кольцо модуляции на ручке — от значения до текущего (LFO1–3 — своя прозрачность,
// ENV — пунктир); пока держат источник — видна вся зона воздействия и степень на ручке.

extension AppModel {
    /// Ручки показывают MOD: зажата MOD на дорожке (из FX и MOD — нажатая последней).
    var modMode: Bool { return modHeld && channel == .track && (!fxHeld || lastPage == .mod) }

    /// Окно сэмпла показывает миниатюры LFO/ENV, пока держат MOD (решение пользователя: отпустили —
    /// сразу гаснут).
    var modPreview: Bool { return modMode }

    /// Удерживаемый источник (1–3 — LFO, 4 — ENV): нажатый последним из зажатых.
    var heldSource: Int? {
        if heldSources.contains(lastSource) { return lastSource }
        return heldSources.min()
    }

    func setSource(_ s: Int, held on: Bool) {
        let previous = heldSource
        if on {
            heldSources.insert(s)
            lastSource = s
            sourceTapped(s)
        } else {
            heldSources.remove(s)
        }
        if previous != heldSource {
            midiRun.assignmentPickup.removeAll()
            midiRun.feedbackHold.removeAll()
            tickMidiFeedback()
        }
    }

    /// Палец держит ручку с назначением: тап по другому источнику — назначение переходит к нему с той же степенью,
    /// двойной тап по назначенному источнику — назначение снимается.
    private func sourceTapped(_ s: Int) {
        let now = Date()
        let double: Bool = lastSourceTap.map { $0.source == s && now.timeIntervalSince($0.at) < 0.35 } ?? false
        lastSourceTap = double ? nil : (s, now)
        for slot in knobFingers {
            guard let a = assign(slot) else { continue }
            if a.lfo != s {
                setAssign(slot, lfo: s, amount: a.amount)
            } else if double {
                clearAssign(slot, lfo: s)
            }
        }
    }

    func setPageHeld(_ page: GridPage, _ on: Bool) {
        if page == .fx { fxHeld = on } else { modHeld = on }
        if on { lastPage = page }
    }

    func pageOn(_ page: GridPage) -> Bool { return page == .fx ? fxHeld : modHeld }

    func latched(_ page: GridPage) -> Bool { return page == .fx ? settings.latchFx : settings.latchMod }

    func setPageToggle(_ page: GridPage, _ on: Bool) {
        guard latched(page) != on else { return }
        updateSettings { s in
            if page == .fx { s.latchFx = on } else { s.latchMod = on }
        }
        if !on { setPageHeld(page, false) }
    }

    /// У экранной кнопки и обычного MIDI-маппинга один режим. LATCH остаётся аппаратным переключателем.
    func midiButtonControl(_ mapping: MidiMapping) -> MidiControl {
        guard mapping.control != .latch, case .button(let name) = mapping.target,
              let page = MidiButtons.fxModPage(name) else { return mapping.control }
        return latched(page) ? .toggle : .momentary
    }

    /// Нажатие FX или MOD. SHIFT + тап — режим toggle кнопки (и обратно); в режиме toggle тап включает страницу,
    /// следующий — выключает, включённая toggle-кнопка выключает другую; иначе — удержание. Пока держат SHIFT + MORPH
    /// (все дорожки), SHIFT занята MORPH: FX и MOD переключают страницу, режим toggle не меняется (17.11).
    func pagePress(_ page: GridPage) {
        if knobShift {
            setPageToggle(page, !latched(page))
            return
        }
        if latched(page) {
            let on = !pageOn(page)
            setLatchedPage(page, on)
            return
        }
        setPageHeld(page, true)
    }

    func setLatchedPage(_ page: GridPage, _ on: Bool) {
        setPageHeld(page, on)
        let other: GridPage = page == .fx ? .mod : .fx
        if on && latched(other) && pageOn(other) { setPageHeld(other, false) }
    }

    func pageRelease(_ page: GridPage) {
        if !latched(page) { setPageHeld(page, false) }
    }

    // MARK: — MORPH

    /// MORPH: тап включает режим; повторный — выключает и возвращает всё, что меняли, на всех дорожках: сразу или
    /// плавно (SETTINGS → MORPH → RETURN, по темпу). Включили снова во время возврата — ручки остаются, где были.
    func toggleMorph() {
        if morph {
            let sec: Double = MorphReturn.seconds(settings.morphReturn, bpm: project.bpm)
            let pts: [MorphPoint] = project.morphReturnPoints()
            if sec > 0 && !pts.isEmpty {
                morphGlide = MorphGlide(points: pts, start: Date.timeIntervalSinceReferenceDate, seconds: sec)
            } else {
                undoMorphEdits()
            }
        } else {
            stopMorphGlide()
        }
        morph.toggle()
    }

    /// Шаг возврата (60 раз в секунду): ручки — к исходным; в конце — всё, что меняли (и назначения); без UNDO (8.11).
    func stepMorphGlide() {
        guard let g = morphGlide else { return }
        let f: Double = (Date.timeIntervalSinceReferenceDate - g.start) / g.seconds
        if f < 1 {
            mutatePlay({ p in p.applyMorphReturn(g.points, f) }, publish: true)
            return
        }
        morphGlide = nil
        editMorph { p in
            for i in p.tracks.indices where p.tracks[i].morphEdited { p.undoMorph(track: i) }
        }
    }

    /// Возврат прерван (MORPH снова включили, UNDO): ручки остаются, где были (без UNDO, 8.11).
    func stopMorphGlide() {
        guard morphGlide != nil else { return }
        morphGlide = nil
        changed()
    }

    /// Вернуть изменения режима MORPH на всех дорожках (MORPH + UNDO; без записи в UNDO, 8.11).
    func undoMorphEdits() {
        stopMorphGlide()
        editMorph { p in
            for i in p.tracks.indices where p.tracks[i].morphEdited { p.undoMorph(track: i) }
        }
    }

    /// Нажатие MORPH. Тап — режим на выбранной дорожке. SHIFT и MORPH держат одновременно (в любом порядке, 3.11) —
    /// режим на всех дорожках (выключен был — включается); отпустили SHIFT, а MORPH держат — снова выбранная дорожка
    /// (режим не сбрасывается; SHIFT ещё раз — снова все), отпустили MORPH, а SHIFT держат — все дорожки, пока держат
    /// SHIFT (18.11, решение пользователя); отпустили обе — MORPH выключается, даже если был включён тапом (3.11). Режимы SWITCH и ALL TRACKS убраны (9.11, решение пользователя).
    /// MODE HOLD (SETTINGS → MORPH, 9.11): нажатие MORPH сразу включает режим на выбранной дорожке, отпускание — выключает.
    func morphPress() {
        morphHeld = true
        morphUsed = false
        morphOffOnRelease = false
        if shiftHeld {
            beginMorphAllHold()
        } else if settings.morphHoldMode {
            morphUsed = true
            if !morph { toggleMorph() }
        }
    }

    /// Нажали SHIFT: при уже зажатой MORPH — режим на всех дорожках, пока держат обе.
    func shiftPressed() {
        shiftHeld = true
        if morphHeld { beginMorphAllHold() }
        syncWidthMidi()
    }

    private func beginMorphAllHold() {
        if morphAllHeld { return }
        morphUsed = true
        morphAllHeld = true
        if !morph { toggleMorph() }
    }

    func morphRelease(cancelled: Bool = false) {
        morphHeld = false
        if morphAllHeld {
            if !shiftHeld { endMorphAllHold() }
            return
        }
        if morphOffOnRelease {
            morphOffOnRelease = false
            if morph { toggleMorph() }
            return
        }
        if settings.morphHoldMode {
            if morph { toggleMorph() }
            return
        }
        if !cancelled && !morphUsed { toggleMorph() }
    }

    /// SHIFT для ручек (тап, удержание, шаг Pitch / Start / End, ручки не крутятся): пока держат SHIFT + MORPH,
    /// SHIFT занята удержанием — ручки крутятся как без неё.
    var knobShift: Bool { return shiftHeld && !morphAllHeld }

    /// Отпустили SHIFT: MORPH ещё держат — режим остаётся, ручки снова меняют выбранную дорожку (18.11, решение
    /// пользователя); MORPH уже отпущена — режим выключается.
    func shiftReleased() {
        shiftHeld = false
        syncWidthMidi()
        guard morphAllHeld else { return }
        if morphHeld {
            morphAllHeld = false
            morphOffOnRelease = true
        } else {
            endMorphAllHold()
        }
    }

    private func endMorphAllHold() {
        morphAllHeld = false
        if morph { toggleMorph() }
    }

    /// Ручка в MORPH меняет параметр на всех дорожках — пока держат SHIFT + MORPH (или осталась зажата SHIFT; не по
    /// оставшемуся флагу).
    var morphAllNow: Bool {
        return morph && morphAllHeld && (morphHeld || shiftHeld)
    }

    /// UNDO: с зажатой MORPH — сбросить изменения режима MORPH (режим не переключается), иначе — обычная отмена.
    func undoTapped() {
        if morphHeld {
            morphUsed = true
            undoMorphEdits()
        } else {
            stopMorphGlide()
            undo()
        }
    }

    /// Назначения ставятся на ручки дорожки и FX (не на MOD, MIX, MST).
    var canAssign: Bool { return channel == .track && !modMode }

    /// Назначение на ручку slot в текущем режиме.
    func assign(_ slot: Int) -> ModAssign? {
        guard canAssign, let p = param(slot) else { return nil }
        return fxMode ? project.fxAssigns[p.id] : track.assigns[p.id]
    }

    /// Степень источника lfo на ручке slot (−1…+1): назначение — на всю ручку, источник один.
    func setAssign(_ slot: Int, lfo: Int, amount: Double) {
        guard canAssign, let p = param(slot), p.id != TrigCondition.id else { return }
        let a = Swift.min(1, Swift.max(-1, amount))
        if fxMode {
            let t = selectedTrack
            edit { pr in pr.fxAssigns[p.id] = ModAssign(lfo: lfo, amount: a, track: t) }
        } else {
            let a2 = ModAssign(lfo: lfo, amount: a)
            if morph {
                let i = selectedTrack
                editMorph { pr in
                    pr.tracks[i].morphAssign(p.id)
                    pr.tracks[i].assigns[p.id] = a2
                }
            } else {
                editTrack { t in t.assigns[p.id] = a2 }
            }
        }
    }

    /// Снять назначение источника lfo с ручки slot (двойной тап с зажатым источником).
    func clearAssign(_ slot: Int, lfo: Int) {
        guard canAssign, let p = param(slot) else { return }
        if fxMode {
            if project.fxAssigns[p.id]?.lfo == lfo { edit { pr in pr.fxAssigns[p.id] = nil } }
        } else if track.assigns[p.id]?.lfo == lfo {
            if morph {
                let i = selectedTrack
                editMorph { pr in
                    pr.tracks[i].morphAssign(p.id)
                    pr.tracks[i].assigns[p.id] = nil
                }
            } else {
                editTrack { t in t.assigns[p.id] = nil }
            }
        }
    }

    /// Выход источника lfo дорожки t (LFO −1…+1, ENV 0…1) — из колбэка, на начало последнего блока.
    func modSource(_ t: Int, _ lfo: Int) -> Double {
        let outs = audio.core.mod.outs
        let i = t * 4 + Swift.max(0, Swift.min(3, lfo - 1))
        return i < outs.count ? Double(outs[i].load()) : 0
    }

    /// Ход источника назначения (как ModEngine): LFO — форма −1…1, Polarity u сдвигает к 0…1 (−(1−u)…1), Invert —
    /// зеркально; ENV — 0…1.
    func sourceRange(_ a: ModAssign) -> (lo: Double, hi: Double) {
        if a.lfo == 4 { return (0, 1) }
        let t: Int = a.track ?? selectedTrack
        guard t >= 0 && t < project.tracks.count else { return (-1, 1) }
        let p: [String: Double] = project.tracks[t].params
        let u: Double = Swift.min(1, Swift.max(0, p["lfo\(a.lfo).polar"] ?? 0))
        let inv: Double = p["lfo\(a.lfo).invert"] ?? 0
        let lo: Double = u - 1
        if inv >= 0.5 { return (-1, -lo) }
        return (lo, 1)
    }

    /// Положение ручки с модуляцией (0…1) — для кольца и стрелки.
    func modulatedNorm(_ state: KnobState) -> Double {
        guard let a = state.assign else { return state.norm }
        let t: Int = a.track ?? selectedTrack
        return Swift.min(1, Swift.max(0, state.norm + a.amount * modSource(t, a.lfo)))
    }

    /// Источники, назначенные на ручки, которые сейчас держит палец (обводка их кнопок).
    var fingerSources: Set<Int> {
        var out = Set<Int>()
        for s in knobFingers {
            if let a = assign(s) { out.insert(a.lfo) }
        }
        return out
    }
}

/// Страница ручек по удержанию: FX или MOD.
enum GridPage {
    case fx
    case mod
}

/// Плавный возврат MORPH: точки, начало (с, системное время), длительность.
struct MorphGlide {
    let points: [MorphPoint]
    let start: Double
    let seconds: Double
}
