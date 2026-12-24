import Core
import Foundation

// Свои значения ручек по умолчанию (KnobDefaults): SHIFT + удержание ручки — запомнить, двойной тап — сбросить;
// SETTINGS → DEFAULTS — забыть все.

/// Где только что сохранено своё по умолчанию из меню PRESETS: EQ или модуль мастера (MasterScope).
enum DefaultSaved: Equatable {
    case eq
    case master(Int)
}

extension AppModel {
    static let knobDefaultsKey = "knobDefaults"

    /// SAVED на кнопке SAVE DEFAULT — на секунду.
    func flashDefault(_ what: DefaultSaved) {
        defaultSaved = what
        Later.run(1.0) {
            if self.defaultSaved == what { self.defaultSaved = nil }
        }
    }

    /// SAVE DEFAULT в PRESETS модуля m: все его параметры — свои по умолчанию (как ручки MST: NEW, двойной тап).
    func saveMasterDefault(_ m: Int) {
        let defs: [String: Double] = MasterChain.defaultValues()
        let master: [String: Double] = project.master
        storeDefaults { d in
            for id in MasterPresetBook.ids(m) {
                d.values[KnobDefaults.key("mst", id)] = master[id] ?? defs[id] ?? 0
            }
        }
        flashDefault(.master(m))
    }

    /// Область ручки slot на текущей странице (MIX — нет).
    func defaultScope(_ slot: Int) -> String? {
        switch channel {
        case .mix: return nil
        case .master: return "mst"
        case .track:
            if modMode { return "mod" }
            if fxMode { return "fx" }
            return KnobDefaults.soundScope(track.sample)
        }
    }

    /// Значение ручки без p-lock (то, что запоминается и сбрасывается).
    private func baseValue(_ p: ParamDef) -> Double {
        if channel == .master { return masterValue(p) }
        if fxMode { return fxValue(p) }
        return track.params[p.id] ?? p.def
    }

    /// Значение спутника (Dly Sync, синхронизация LFO) на текущей странице.
    private func companionValue(_ id: String) -> Double {
        if fxMode { return project.fxValue(track: selectedTrack, id) }
        return track.params[id] ?? 0
    }

    private func storeDefaults(_ change: (inout KnobDefaults) -> Void) {
        change(&knobDefaults)
        UserDefaults.standard.set(knobDefaults.encode(), forKey: AppModel.knobDefaultsKey)
    }

    /// SHIFT + неподвижное удержание: через секунду значение становится своим по умолчанию.
    func saveKnobDefault(_ slot: Int) {
        guard let scope = defaultScope(slot), let p = param(slot, shiftAlternate: false), !p.id.isEmpty else { return }
        let v: Double = baseValue(p)
        let c: String? = KnobDefaults.companion(p.id)
        let cv: Double? = c.map { companionValue($0) }
        storeDefaults { d in
            d.values[KnobDefaults.key(scope, p.id)] = v
            if let c = c, let cv = cv { d.values[KnobDefaults.key(scope, c)] = cv }
        }
        defaultFlash = slot
        Later.run(1.0) {
            if self.defaultFlash == slot { self.defaultFlash = nil }
        }
    }

    /// Двойной тап: к своему значению по умолчанию; уже на нём (или своего нет) — к заводскому.
    func resetKnob(_ slot: Int) {
        guard let scope = defaultScope(slot), let p = param(slot), !p.id.isEmpty else { return }
        // RATE resets its speed in the current mode. SHIFT + tap selects Pitch or Stretch.
        let c: String? = p.id == "rate" ? nil : KnobDefaults.companion(p.id)
        let cur: Double = baseValue(p)
        let curC: Double? = c.map { companionValue($0) }
        var v: Double = p.def
        var cv: Double? = c.map { Params.byId[$0]?.def ?? 0 }
        if let own = knobDefaults.value(scope, p.id) {
            let ownC: Double? = c.flatMap { knobDefaults.value(scope, $0) }
            let same: Bool = abs(own - cur) < 1e-9 && (ownC == nil || ownC == curC)
            if !same {
                v = own
                if let oc = ownC { cv = oc }
            }
        }
        // Заводское Dly Time — пункт по темпу.
        if p.id == "dly.time" && cv == 1 && v != v.rounded() { v = v.rounded() }
        let i: Int = selectedTrack
        let id: String = p.id
        switch channel {
        case .master:
            edit { pr in pr.master[id] = v }
        case .track where fxMode:
            edit { pr in
                pr.setFx(track: i, id, v)
                if let c = c, let cv = cv { pr.setFx(track: i, c, cv) }
                if !Project.trackFx(id) { writeLead(&pr) }
            }
        default:
            edit { pr in
                pr.tracks[i].params[id] = v
                if let c = c, let cv = cv { pr.tracks[i].params[c] = cv }
            }
        }
    }

    /// SETTINGS → DEFAULTS: сколько своих значений запомнено (EQ дорожки и мастера — по одному).
    var knobDefaultsCount: Int {
        let knobs: Int = knobDefaults.values.keys.filter { k in
            !(k.hasSuffix("/dly.sync") || k.hasSuffix("/" + Params.rateModeId)
              || Params.lfoSyncIds.contains { k.hasSuffix("/" + $0) })
        }.count
        return knobs + (knobDefaults.eqTrack == nil ? 0 : 1) + (knobDefaults.eqMaster == nil ? 0 : 1)
    }

    func clearKnobDefaults() {
        storeDefaults { d in d = KnobDefaults() }
    }
}

/// Цель и состояние SHIFT в начале касания.
struct KnobShiftTarget: Equatable {
    let generation: UInt64
    let context: MidiContext
    let trackID: Int
    let projectID: String
    let parameter: String?

    init(model: AppModel, slot: Int) {
        generation = model.knobShiftGeneration
        context = model.midiContext
        trackID = model.track.id
        projectID = model._session.id
        parameter = model.param(slot, shiftAlternate: false)?.id
    }
}

struct KnobShiftPress {
    var gesture: KnobShiftGesture
    let target: KnobShiftTarget
    var holdTask: LaterTask? = nil

    init(model: AppModel, slot: Int, time: Double) {
        gesture = KnobShiftGesture(beganAt: time)
        target = KnobShiftTarget(model: model, slot: slot)
    }

    mutating func cancel() {
        holdTask?.cancel()
        gesture.cancel()
    }
}

extension AppModel {
    func holdKnobShiftPress(_ slot: Int, _ press: inout KnobShiftPress) -> Bool {
        guard knobShift, press.target == KnobShiftTarget(model: self, slot: slot) else { return false }
        let canSave = !isTrigConditionKnob(slot)
        let now = max(ProcessInfo.processInfo.systemUptime, press.gesture.beganAt + 1)
        guard press.gesture.hold(at: now, canSaveDefault: canSave) == .saveDefault else { return false }
        saveKnobDefault(slot)
        return true
    }

    func finishKnobShiftPress(_ slot: Int, _ press: KnobShiftPress, previous: KnobTap?) -> KnobTap? {
        press.holdTask?.cancel()
        guard knobShift, press.target == KnobShiftTarget(model: self, slot: slot) else { return nil }

        let tapOnly = isTrigConditionKnob(slot)
        let tap = KnobTap(time: ProcessInfo.processInfo.systemUptime, shifted: true, shiftTarget: press.target)
        switch press.gesture.release(at: tap.time, canSaveDefault: !tapOnly) {
        case .saveDefault:
            saveKnobDefault(slot)
        case .tap:
            if tapOnly || isSubLevelKnob(slot) {
                knobShiftTap(slot)
            } else if let previous, tap.pairs(with: previous) {
                knobShiftTap(slot, undo: true)
                performKnobDoubleTap(slot)
            } else {
                knobShiftTap(slot)
                return tap
            }
        case nil:
            break
        }
        return nil
    }

    func performKnobDoubleTap(_ slot: Int) {
        if heldSteps.isEmpty && canAssign, let src = heldSource {
            clearAssign(slot, lfo: src)
        } else {
            knobDoubleTap(slot)
        }
    }
}
