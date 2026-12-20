import Core
import Foundation

// Страница FX (удержание кнопки FX): ручки общих эффектов — Reverb, Delay, Drive, Duck (сетка FX).
// Значения принадлежат клипу-лидеру (как гамма и нота); с зажатым шагом — p-lock FX на шаге (меняет FX на время шага).

extension AppModel {
    /// Ручки показывают FX: зажата FX на дорожке.
    var fxMode: Bool { return fxHeld && channel == .track && (!modHeld || lastPage == .fx) }

    /// Параметр ручки FX; SC Source — только среди существующих дорожек, подписи — имена дорожек.
    func fxParam(_ slot: Int) -> ParamDef {
        let p = Params.fxGrid[slot]
        if p.id == "dly.time" && !delaySynced { return Params.dlyTimeFree }
        if p.id != "sc.source" { return p }
        let names: [String] = project.tracks.map { $0.name }
        return ParamDef(id: p.id, label: p.label, kind: .stepped, min: 0, max: Double(max(0, names.count - 1)), def: 0,
                        options: names) { v in
            let i = Int(v.rounded())
            return i >= 0 && i < names.count ? names[i] : ""
        }
    }

    // MARK: — картинка FX в окне сэмпла (FxPreview)

    /// Картинка видна: на дорожке палец на ручке FX или ручку FX только что повернули с MIDI (SETTINGS → APPEARANCE →
    /// FX ANIMATION включён).
    var fxPicture: Bool {
        return settings.fxPictures && channel == .track && (fxMidiShow || (fxMode && !knobFingers.isEmpty))
    }

    /// Палец (или нажатие энкодера) на ручке FX — картинка её колонки.
    func fxFinger(_ slot: Int) {
        if fxMode { fxPicCol = slot / 4 }
    }

    /// Поворот ручки FX с MIDI: картинка колонки, гаснет через 0,5 с после последнего поворота.
    func fxMidiPulse(_ slot: Int) {
        fxPicCol = slot / 4
        fxMidiShow = true
        fxMidiTask?.cancel()
        fxMidiTask = Later.run(0.5) { [weak self] in
            self?.fxMidiShow = false
        }
    }

    /// Значение FX на картинке — как на ручке: p-lock зажатого шага, иначе FX клипа.
    func fxShown(_ id: String) -> Double {
        if let held = heldSteps.min(), let v = track.step(held)?.locks[id] { return Params.effectiveDuckValue(id, v) }
        return Params.effectiveDuckValue(id, project.fxValue(track: selectedTrack, id))
    }

    /// Значение FX клипа (без p-lock).
    func fxValue(_ p: ParamDef) -> Double {
        return Params.effectiveDuckValue(p.id, project.fxValue(track: selectedTrack, p.id))
    }

    /// Поворот ручки FX без зажатого шага: Reverb, Delay, Drive — в клип выбранной дорожки (TrackFx.swift), Duck —
    /// в проект и в клип лидера.
    func setFx(_ p: ParamDef, _ v: Double) {
        let i: Int = selectedTrack
        edit { pr in
            pr.setFx(track: i, p.id, v)
            if !Project.trackFx(p.id) { writeLead(&pr) }
        }
    }

    // MARK: — по темпу: SHIFT + тап по Dly Time и по Speed LFO

    /// Время Delay по темпу (Dly Sync; по умолчанию — да).
    var delaySynced: Bool {
        return project.fxValue(track: selectedTrack, "dly.sync") >= 0.5
    }

    /// LFOn (0…2) выбранной дорожки по темпу.
    func lfoSynced(_ l: Int) -> Bool {
        return (track.params[Params.lfoSyncIds[l]] ?? 0) >= 0.5
    }

    /// Параметр ручки MOD: Speed LFO по темпу — подпись пунктом (1/4, 1 bar…).
    func modParam(_ slot: Int) -> ParamDef {
        let p: ParamDef = Params.modGrid[slot]
        let l: Int = lfoSpeedIndex(slot)
        if l >= 0 && lfoSynced(l) { return Params.lfoSpeedSync(l + 1) }
        return p
    }

    /// Номер LFO (0…2), чья ручка Speed стоит в ячейке MOD slot; иначе −1. По id, а не по месту на сетке (8.11:
    /// ручки переставлены группами по строкам — прежде Speed стоял в ячейках 4…6).
    func lfoSpeedIndex(_ slot: Int) -> Int {
        if slot < 0 || slot >= Params.modGrid.count { return -1 }
        let id: String = Params.modGrid[slot].id
        for l in 0..<3 where id == "lfo\(l + 1).speed" { return l }
        return -1
    }

    /// RATE выбранной дорожки в режиме TSTR (таймстретч); по умолчанию — PTCH.
    var rateStretch: Bool {
        return (track.params[Params.rateModeId] ?? 0) >= 0.5
    }

    /// Тип фильтра выбранной дорожки (FilterType; LADDER у не-SUB — LP).
    var filterType: Int {
        return FilterType.effective(FilterType.of(track.params[Params.filterTypeId]), sound: track.sample)
    }

    /// SHIFT + тап по Filter — следующий тип текущего движка; открытый
    /// фильтр остаётся открытым, иначе частота прежняя. Одна запись UNDO.
    func filterShiftTap(undo: Bool) {
        let from: Int = filterType
        let to: Int = FilterType.next(from, sound: track.sample, back: undo)
        let cur: Double = track.params["filter"] ?? Params.filterDef(from).def
        let v: Double = FilterType.valueAfterSwitch(cur, from: from, to: to)
        editTrack { t in
            t.params[Params.filterTypeId] = Double(to)
            t.params["filter"] = v
        }
    }

    func isTrigConditionKnob(_ slot: Int) -> Bool {
        guard let id = param(slot)?.id else { return false }
        return id == "prob" || id == TrigCondition.id
    }

    func isSubLevelKnob(_ slot: Int) -> Bool {
        return channel == .track && !modMode && !fxMode && SynthKey.engine(track.sample) == Jambo.sub &&
            Params.grid(sound: track.sample)[slot].id == "timbre"
    }

    /// SHIFT + тап по ручке: Chance / Trig Condition, Dly Time и Speed LFO — по темпу или свободно, RATE — PTCH / TSTR, Filter — тип, у ANALOG — модуляция,
    /// октава B и режим (undo — второй тап двойного: отменить первый); true — тап обработан.
    @discardableResult
    func knobShiftTap(_ slot: Int, undo: Bool = false) -> Bool {
        guard channel == .track else { return false }
        if isTrigConditionKnob(slot) {
            editTrack { $0.showsTrigCondition.toggle() }
            return true
        }
        if !modMode && !fxMode && SynthKey.engine(track.sample) == Jambo.analog, let id = param(slot)?.id,
           analogShiftTap(id, undo: undo) {
            return true
        }
        if isSubLevelKnob(slot) {
            if !heldSteps.isEmpty {
                let steps = heldSteps
                usedSteps.formUnion(steps)
                editTrack { track in
                    let base = track.params[SubShape.id] ?? 0
                    for index in steps {
                        let from = track.step(index)?.locks[SubShape.id] ?? base
                        track.setLock(index, SubShape.id, SubShape.next(from, back: undo))
                    }
                }
            } else {
                editTrack { track in
                    track.params[SubShape.id] = SubShape.next(track.params[SubShape.id] ?? 0, back: undo)
                }
            }
            return true
        }
        if !modMode && !fxMode && param(slot)?.id == "filter" {
            filterShiftTap(undo: undo)
            return true
        }
        // Слежение ударных за нотами (14.11): 1.1 KICK, SNARE, HAT, CLAP, PERC.
        if !modMode && !fxMode, let id = param(slot)?.id, pitchKeyShiftTap(id) { return true }
        // TAP (SETTINGS → SAMPLER): Pitch — по полутонам / плавно, Start и End — доли сэмпла / плавно.
        if !modMode && !fxMode, let id = param(slot)?.id, stepByTap(id) {
            let key: String = Params.stepModeId(id)
            let on: Bool = !stepToggled(id)
            editTrack { t in t.params[key] = on ? 1 : 0 }
            return true
        }
        if !modMode && !fxMode && param(slot)?.id == "rate" {
            let on: Bool = !rateStretch
            editTrack { t in t.params[Params.rateModeId] = on ? 1 : 0 }
            return true
        }
        if modMode {
            let l: Int = lfoSpeedIndex(slot)
            guard l >= 0 else { return false }
            let id: String = Params.lfoSyncIds[l]
            let on: Bool = !lfoSynced(l)
            editTrack { t in t.params[id] = on ? 1 : 0 }
            return true
        }
        guard fxMode, Params.fxGrid[slot].id == "dly.time" else { return false }
        // Время сохраняется: по темпу — ближайший пункт, свободно — те же мс.
        let v: Double = fxValue(fxParam(slot))
        let bpm: Double = project.bpm
        let toSync: Bool = !delaySynced
        let nv: Double
        if toSync {
            nv = Double(Params.nearestDelayDiv(ms: Params.dlyFreeMs(v), bpm: bpm))
        } else {
            let k: Int = min(Params.delayDivs.count - 1, max(0, Int(v.rounded())))
            nv = Params.dlyFreeValue(ms: Params.delayDivs[k].beats * 60000 / max(1, bpm))
        }
        let i: Int = selectedTrack
        edit { pr in
            pr.setFx(track: i, "dly.sync", toSync ? 1 : 0)
            pr.setFx(track: i, "dly.time", nv)
        }
        return true
    }
}

extension AppModel {
    /// ANALOG: SHIFT + тап по WAVE A — модуляция вкл./выкл., по WAVE B — октава B, по AMOUNT — следующий режим
    /// (AnalogMod); одна запись UNDO. false — ручка не из этих.
    func analogShiftTap(_ id: String, undo: Bool) -> Bool {
        let mod: Double = track.params[AnalogMod.modId] ?? 0
        if id == "harm" {
            let v: Double = AnalogMod.toggled(mod)
            editTrack { t in t.params[AnalogMod.modId] = v }
            return true
        }
        if id == "timbre" {
            let on: Bool = (track.params[AnalogMod.octId] ?? 0) < 0.5
            editTrack { t in t.params[AnalogMod.octId] = on ? 1 : 0 }
            return true
        }
        if id == "morph" && AnalogMod.mode(mod) > 0 {
            let v: Double = AnalogMod.cycled(mod, back: undo)
            editTrack { t in t.params[AnalogMod.modId] = v }
            return true
        }
        return false
    }
}
