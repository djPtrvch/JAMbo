import Core
import JAMboAudio
import Foundation

// Звук дорожки в интерфейсе: загрузка файлов, папка и стрелки,
// меню звука, редактор сэмпла (обрезка, TRIM, NORMALIZE, MONO, CLEAR, маркеры нарезки, ▶), полоса
// воспроизведения, живые ноты, микшер (громкости, M, S, меню дорожки, перестановка), перенос страниц.

/// Звучащий голос сэмпла: позиция считается по времени от начала ноты (модуляция Pitch не учитывается).
struct VoiceHead {
    let track: Int
    let hash: UInt64
    let frame: Int64
    let a: Double
    let b: Double
    let rate: Double
    let frames: Int
}

/// Меню звука: для дорожки (steps пустой) или для зажатых шагов (запомнены при открытии).
struct SoundMenuState: Equatable {
    let steps: [Int]
}

/// Выбор файлов: на дорожку или звуком зажатых шагов.
struct ImportTarget: Equatable {
    let track: Int
    let steps: [Int]
}

/// Меню дорожки у ручки громкости (MIX): slot — ручка; add — серая ручка (ADD TRACK).
struct TrackMenuState: Equatable {
    let slot: Int
    let add: Bool
}

extension AppModel {
    // MARK: — снимки звука

    private func usesWavetable(_ sound: TrackSound, clip: Clip?) -> Bool {
        if SynthKey.engine(sound.sample) == Jambo.wtable { return true }
        return clip?.pages.contains { page in
            page.contains { step in step.on && step.sound.flatMap(SynthKey.engine) == Jambo.wtable }
        } ?? false
    }

    /// Таблицы, которые могут понадобиться при переключении клипа или пресета.
    var projectTableKeys: [String] {
        var keys: [String] = []
        for t in project.tracks {
            for item in t.folder.items {
                if let preset = item.preset, SynthKey.engine(preset.sound) == Jambo.wtable {
                    keys.append(preset.table ?? "")
                }
            }
            if usesWavetable(t.sound, clip: t.clipFilled(t.slot) ? t.clips[t.slot] : nil) { keys.append(t.table) }
            if let home = t.home, usesWavetable(home, clip: nil) { keys.append(home.table) }
            for (slot, clip) in t.clips.enumerated() where clip != nil {
                let sound = t.sound(slot: slot)
                if usesWavetable(sound, clip: clip) { keys.append(sound.table) }
            }
            // Блок аранжировки может содержать свой WTABLE p-lock, отсутствующий в сетке.
            if t.blocks.contains(where: { usesWavetable(t.sound, clip: $0.pattern) }) { keys.append(t.table) }
        }
        var seen: Set<String> = []
        return keys.filter { seen.insert($0).inserted }
    }

    private func playbackWavetables(next: [Int]) -> [(String, WavetableStore.Source)] {
        var keys: [(String, WavetableStore.Source)] = []
        for (i, t) in project.tracks.enumerated() {
            if needsCurrentWavetable(t, selected: i == selectedTrack) { keys.append((t.table, .currentSound)) }
            let slot = next[i]
            if slot != t.slot, t.clipFilled(slot) {
                let sound = t.sound(slot: slot)
                if usesWavetable(sound, clip: t.clips[slot]) { keys.append((sound.table, .queuedClip)) }
            } else if let home = t.home, usesWavetable(home, clip: nil) {
                keys.append((home.table, .currentSound))
            }
        }
        return keys
    }

    private func needsCurrentWavetable(_ track: Track, selected: Bool) -> Bool {
        usesWavetable(track.sound, clip: track.clipFilled(track.slot) ? track.clips[track.slot] : nil)
            || (selected && usesWavetable(track.sound, clip: track.openClip))
            || (timelineLock && track.blocks.contains { usesWavetable(track.sound, clip: $0.pattern) })
    }

    /// Браузер таблиц: свои таблицы открытой папки — заранее (тап звучит сразу); прочие свои, не нужные проекту, —
    /// из кэша. Не больше preloadLimit таблиц папки (своя таблица до 256 кадров — до ~8 МБ).
    func preloadFolderTables() {
        guard tableMode else { return }
        let folder: [String] = libItems.filter { $0.kind == .table }.compactMap { $0.key }
        let list: [String] = Array(folder.prefix(AppModel.preloadLimit))
        wavetables.prune(keep: Set(projectTableKeys).union(list))
        wavetables.preload(list)
    }

    static let preloadLimit = 24

    func publishAudio() {
        let next = nextSlots
        publishedNext = next
        let playback = playbackWavetables(next: next)
        playbackTableKeys = Set(playback.map { $0.0 })
        var tables: [String: WtTable] = [:]
        // Пока новая таблица дорожки строится, в снимке остаётся её последняя готовая таблица.
        for (i, t) in project.tracks.enumerated() where playbackTableKeys.contains(t.table) {
            if let wt = wavetables.ready[t.table] {
                heldTables[i] = wt
            } else if let held = heldTables[i] {
                tables[t.table] = held
            }
        }
        for (key, source) in playback {
            if let ready = requestProjectWavetable(key, source: source) { tables[key] = ready }
        }
        for key in projectTableKeys where !playbackTableKeys.contains(key) {
            if let ready = requestProjectWavetable(key, source: .projectPreload) { tables[key] = ready }
        }
        audio.core.publish(project, samples: store.samples, map: settings.sliceMap, octave: octave, octaves: octaves,
                           tables: tables,
                           scSends: settings.scSends,
                           levelRelative: settings.levelRelative, stretchBeat: settings.stretchBeat,
                           master: mixMaster,
                           extra: libPreviewKey.map { [$0] } ?? [], next: next, rebind: rebindNext,
                           refB: refBActive, warpFollow: settings.warpProjectBpm)
        refBSent = refBActive
        rebindNext = false
        syncArp()
        ensureRoots()
    }

    @discardableResult
    private func requestProjectWavetable(_ key: String, source: WavetableStore.Source) -> WtTable? {
        if let ready = wavetables.ready[key] {
            pendingTables.remove(key)
            return ready
        }
        guard pendingTables.insert(key).inserted else {
            wavetables.promoteTable(key, source: source)
            return nil
        }
        return wavetables.table(key, source: source) { [weak self] in
            guard let self else { return }
            self.pendingTables.remove(key)
            // Фоновый кэш сам по себе не требует нового снимка. Нужную таблицу публикуем сразу.
            guard self.playbackTableKeys.contains(key) else { return }
            self.wavetableSerial += 1
            self.publishAudio()
        }
    }

    func prioritizeClipTable(_ track: Track, slot: Int) {
        guard track.clipFilled(slot) else { return }
        let sound = track.sound(slot: slot)
        if usesWavetable(sound, clip: track.clips[slot]) {
            requestProjectWavetable(sound.table, source: .queuedClip)
        }
    }

    /// Клип, который дорожка, вероятно, запустит следующим (−1 — неизвестно): ожидающий, ожидающая строка, следующая
    /// строка (строки идут дальше), без игры — строка старта.
    var nextSlots: [Int] {
        let rows: Int = project.visibleRows
        var row: Int = -1
        if live.sceneQueued >= 0 {
            row = live.sceneQueued
        } else if !playing {
            row = min(project.arrStart, rows - 1)
        } else if live.sceneRow >= 0 && !project.rowLoop {
            if live.sceneRow + 1 < rows {
                row = live.sceneRow + 1
            } else if !project.arrEndStop {
                row = min(project.arrStart, rows - 1)
            }
        }
        return project.tracks.indices.map { t in
            let q: Int = t < live.queued.count ? live.queued[t] : Launcher.none
            return q >= 0 ? q : row
        }
    }

    /// Голоса из колбэка → полоса воспроизведения.
    func drainVoices() {
        var changed = false
        while let e = audio.core.sampler.out.pop() {
            switch e {
            case .start(let v, let t, let h, let f, let a, let b, let r, let n):
                heads[v] = VoiceHead(track: t, hash: h, frame: f, a: a, b: b, rate: r, frames: n)
                changed = true
            case .end(let v):
                heads[v] = nil
                if v == Sampler.previewVoice { previewOn = false }
                changed = true
            case .none:
                break
            }
        }
        if changed && headCount != heads.count { headCount = heads.count }
    }

    /// Кадр ядра, который слышен сейчас (по времени хоста с поправкой на задержку выхода).
    func heardFrame() -> Double {
        let c = audio.core.sequencer.clock.read()
        if c.blockHost <= 0 { return Double(audio.core.framesRendered) }
        let heard: Double = audio.hostNow() - audio.outputLatency
        return c.blockFrame + (heard - c.blockHost) * AudioCore.sampleRate
    }

    /// Полосы воспроизведения сэмпла key дорожки track: доля длины и непрозрачность (линия ноты тает за 1,2 с).
    func playheads(track: Int, key: String) -> [(f: Double, a: Double)] {
        if key.isEmpty || heads.isEmpty { return [] }
        let h = SoundKey.hash(key)
        let now = heardFrame()
        var out: [(f: Double, a: Double)] = []
        for v in heads.values where v.hash == h && (v.track == track || v.track < 0) {
            let dt: Double = now - Double(v.frame)
            if dt < 0 { continue }
            let f: Double = v.a + dt * v.rate / Double(max(1, v.frames))
            let alpha: Double = v.track < 0 ? 1 : 1 - dt / AudioCore.sampleRate / 1.2
            let inside: Bool = v.rate >= 0 ? f < v.b : f > v.b
            if inside && alpha > 0.02 { out.append((f, alpha)) }
        }
        return out
    }

    // MARK: — что показывает окно сэмпла

    /// Зажатый шаг (первый) на выбранной дорожке.
    var firstHeld: Int? {
        return channel == .track ? heldSteps.min() : nil
    }

    /// Звук окна сэмпла: пока зажат шаг со своим звуком — его звук.
    var shownSound: String {
        if let h = firstHeld, let s = track.step(h)?.sound { return s }
        return track.sample
    }

    /// Значение ручки для окна синта и иконки: p-lock зажатого шага, при игре — играющего шага, иначе ручка дорожки
    /// (как knobState).
    func synthValue(_ p: ParamDef) -> Double {
        let t = track
        if let held = firstHeld {
            if let v = t.step(held)?.locks[p.id] { return v }
        } else if playing {
            let pos = trackPlayPos
            if pos >= 0, let v = t.step(pos)?.locks[p.id] { return v }
        }
        return t.params[p.id] ?? p.def
    }

    /// Значения иконки движка: ручки 1.1–1.4 и Decay 2.2 (0…1); ступенчатая — по пункту, как в прототипе превью:
    /// пункт i из s — i / (s − 1) (первый — 0, последний — 1; между пунктами форма перетекает при сглаживании).
    func iconValues(_ engine: Int) -> IconValues {
        let grid: [ParamDef] = Params.synthGrids[engine]
        func norm(_ slot: Int) -> Double {
            let p = grid[slot]
            // Ступенчатая: toNorm — уже i / (s − 1).
            return p.toNorm(synthValue(p))
        }
        // Ручки движка — строка 1 (места 0…3), Decay — 2.2 (место 5; 8.11 — группы в строках).
        var v = IconValues(h: norm(0), t: norm(1), m: norm(2), q: norm(3), d: norm(5))
        if engine == Jambo.analog {
            // С зажатым шагом пресет-лока — значения его пресета.
            let t: Track = track
            let held: [String: Double] = firstHeld.flatMap { t.step($0)?.locks } ?? [:]
            v.am = AnalogMod.mode(held[AnalogMod.modId] ?? t.params[AnalogMod.modId] ?? 0)
            v.ao = (held[AnalogMod.octId] ?? t.params[AnalogMod.octId] ?? 0) >= 0.5
        }
        return v
    }

    func sample(_ key: String) -> SampleData? {
        return key.isEmpty ? nil : store.data(key)
    }

    /// Имя таблицы WTABLE: встроенная — своё имя; своя (wt:…) — имя пресета таблицы в папке дорожки, иначе имя в
    /// библиотеке, иначе TABLE.
    func tableName(_ key: String) -> String {
        if WavetableKey.parseUser(key) == nil { return WavetableKey.name(key) }
        for it in track.folder.items {
            if let p = it.preset, p.table == key, !p.name.isEmpty { return p.name }
        }
        if let n = library.nodes.first(where: { $0.kind == .table && $0.key == key }) { return n.name }
        return WavetableKey.name(key)
    }

    func sampleName(_ key: String) -> String {
        if key.isEmpty { return "No sample" }
        return project.files[key] ?? "file"
    }

    func sampleRoot(_ key: String) -> Int? {
        return project.roots[key]
    }

    // MARK: — загрузка файлов

    /// Выбранные файлы: все ложатся в папку дорожки, первый звучит (для шагов — первый становится их звуком).
    func importFiles(_ urls: [URL]) {
        guard let target = importTarget else { return }
        importTarget = nil
        let dir = store.dir
        Task.detached(priority: .userInitiated) {
            var loaded: [SampleStore.Loaded] = []
            for u in urls {
                if let l = await SampleStore.decodeMedia(u, dir: dir) { loaded.append(l) }
            }
            let result = loaded
            await MainActor.run { self.addLoaded(result, target) }
        }
    }

    private func addLoaded(_ loaded: [SampleStore.Loaded], _ target: ImportTarget) {
        if loaded.isEmpty { return }
        for l in loaded { store.add(l.key, l.data) }
        samplesVersion += 1
        let keys: [String] = loaded.map { $0.key }
        let i = target.track
        guard i < project.tracks.count else { return }
        ensureLibrary()
        let marks: [String: SampleMarks] = library.marks
        edit { p in
            for l in loaded {
                p.files[l.key] = l.name
                if let r = l.root { p.roots[l.key] = r }
                p.tracks[i].applyMarks(l.key, marks[l.key])
            }
            if target.steps.isEmpty {
                p.tracks[i].addSamples(keys)
            } else {
                p.tracks[i].addSamplesQuiet(keys)
                p.tracks[i].setStepSound(target.steps, keys[0])
            }
        }
    }

    // MARK: — стрелки и меню звука

    /// Стрелка: соседний звук папки; с зажатыми шагами — звук этих шагов (p-lock).
    func folderArrow(_ dir: Int) {
        guard channel == .track else { return }
        let held = heldSteps
        if held.isEmpty {
            editTrack { t in
                t.stepFolder(dir)
                if SynthKey.engine(t.sample) == Jambo.wtable {
                    requestProjectWavetable(t.table, source: .selection)
                }
            }
        } else {
            usedSteps.formUnion(held)
            editTrack { t in t.stepFolderOnSteps(held.sorted(), dir) }
        }
    }

    /// Подпись между стрелками: «номер / всего».
    var folderLabel: String {
        let pos = track.folderPos(held: firstHeld)
        if pos.1 == 0 { return "folder" }
        return "\(pos.0 > 0 ? String(pos.0) : "–") / \(pos.1)"
    }

    /// Тап по окну сэмпла: меню звука (зажаты шаги — для них; пальцы потом можно убрать).
    func openSoundMenu() {
        guard channel == .track else { return }
        let held = heldSteps.sorted()
        usedSteps.formUnion(held)
        soundMenu = SoundMenuState(steps: held)
    }

    /// Меню звука шагов → TRACK: снова звук дорожки.
    func stepSoundToTrack(_ steps: [Int]) {
        editTrack { t in t.setStepSound(steps, nil) }
    }

    /// Голоса синта.
    func installSynth() {
        audio.core.installSynth()
    }

    /// SYNTH: движок на дорожку или, с зажатыми шагами, — их свой звук.
    func pickSynth(_ engine: Int, steps: [Int]) {
        let key = SynthKey.key(engine)
        if steps.isEmpty {
            let kd: KnobDefaults = knobDefaults
            editTrack { t in t.setSynth(engine, defaults: kd) }
        } else {
            editTrack { t in t.setStepSound(steps, key) }
        }
    }

    /// SAMPLER: дорожка без звука и сразу чистое окно редактора сэмпла (LOAD).
    func cleanSampler() {
        let kd: KnobDefaults = knobDefaults
        editTrack { t in
            // С синта на сэмплер — ручки сэмплера по своим значениям по умолчанию.
            let fromSynth: Bool = SynthKey.engine(t.sample) != nil
            t.sample = ""
            if fromSynth { kd.applySound(to: &t) }
        }
        openEditor()
    }

    // MARK: — редактор сэмпла

    func openEditor() {
        browser = nil
        patternView = false
        editorOpen = true
        eqView = false
        closeRoll()
        closeArrange()
        closeMasterWindowShown()
    }

    func closeEditor() {
        editorOpen = false
        editorWarp = false
        releaseFlag()
        if previewOn { audio.core.events.push(.previewStop) }
    }

    /// Сэмпл выбранной дорожки для редактора ('' — нет или не дорожка).
    var editorKey: String {
        return channel == .track ? track.sample : ""
    }

    /// TRIM, NORMALIZE, MONO: отредактированная копия сразу на дорожке (в папке — на месте исходного).
    func applyEdit(_ make: @escaping (SampleData) -> SampleData,
                   carry: ((inout Track, String, String) -> Void)? = nil) {
        let key = editorKey
        guard let src = sample(key) else { return }
        let i = selectedTrack
        let dir = store.dir
        let name = sampleName(key)
        let root = sampleRoot(key)
        Task.detached(priority: .userInitiated) {
            let out = make(src)
            let newKey = SampleStore.store(out, dir: dir)
            await MainActor.run {
                self.store.add(newKey, out)
                self.samplesVersion += 1
                guard i < self.project.tracks.count else { return }
                self.edit { p in
                    p.files[newKey] = name
                    if let r = root { p.roots[newKey] = r }
                    carry?(&p.tracks[i], key, newKey)
                    p.tracks[i].replaceSample(key, newKey)
                }
            }
        }
    }

    /// TRIM: маркеры нарезки и метки WARP внутри оставленного — к копии (редактор показывает то же место).
    func trimSample(_ a: Double, _ b: Double) {
        guard let src = sample(editorKey) else { return }
        let frames: Int = src.frames
        let det: Double = src.loopBpm
        let fol: Double? = warpFollowBpm
        let (i0, i1) = SampleEdit.trimRange(frames, a, b)
        editorRemap = (Double(i0) / Double(frames), Double(i1) / Double(frames))
        applyEdit({ SampleEdit.trim($0, a, b) }, carry: { t, old, new in
            t.carryTrim(old, new, frames: frames, i0, i1, detectedBpm: det, follow: fol)
        })
    }

    /// NORMALIZE и MONO: маркеры нарезки и метки WARP — к копии как были; масштаб редактора остаётся.
    private func applySameLength(_ make: @escaping (SampleData) -> SampleData) {
        guard let src = sample(editorKey) else { return }
        let frames: Int = src.frames
        let det: Double = src.loopBpm
        let fol: Double? = warpFollowBpm
        editorRemap = (0, 1)
        applyEdit(make, carry: { t, old, new in
            t.carryTrim(old, new, frames: frames, 0, frames, detectedBpm: det, follow: fol)
        })
    }

    /// CUT: без выделенного a…b (стык — кроссфейд 5 мс); маркеры нарезки и метки WARP — к копии со сдвигом.
    func cutSample(_ a: Double, _ b: Double) {
        guard let src = sample(editorKey), let (i0, i1) = SampleEdit.cutRange(src.frames, a, b) else { return }
        let frames: Int = src.frames
        let det: Double = src.loopBpm
        let fol: Double? = warpFollowBpm
        editorRemap = nil
        applyEdit({ SampleEdit.cut($0, a, b) }, carry: { t, old, new in
            t.carryCut(old, new, frames: frames, i0, i1, detectedBpm: det, follow: fol)
        })
    }

    func normalizeSample() {
        applySameLength { SampleEdit.normalize($0) }
    }

    func monoSample() {
        applySameLength { SampleEdit.mono($0) }
    }

    func clearSample() {
        editTrack { t in t.clearSample() }
    }

    /// ▶: выделение (или весь сэмпл) в исходной высоте сразу на выход; повторный тап — стоп.
    func togglePreview(_ a: Double, _ b: Double) {
        ensureAudio()
        if previewOn {
            audio.core.events.push(.previewStop)
            return
        }
        let key = editorKey
        if key.isEmpty { return }
        previewOn = true
        audio.core.events.push(.preview(hash: SoundKey.hash(key), a: a, b: b))
    }

    // MARK: — маркеры нарезки

    var editorMarks: [SliceMark] {
        return track.sliceMarks(editorKey)
    }

    var editorMarkNotes: [Int] {
        return Slices.notes(editorMarks, map: settings.sliceMap, scale: project.scale, root: project.root, octave: octave)
    }

    func addSlice(at f: Double) {
        let key = editorKey
        if key.isEmpty { return }
        editTrack { t in t.addSlice(key, at: f) }
    }

    func deleteSlice(_ idx: Int) {
        let key = editorKey
        editTrack { t in t.deleteSlice(key, idx) }
    }

    /// Внутри жеста (beginGesture / endGesture): одна запись в UNDO.
    func moveSlice(_ idx: Int, at f: Double, gap: Double) {
        let key = editorKey
        editTrack { t in t.moveSlice(key, idx, at: f, gap: gap) }
    }

    /// Держат флажок + клавиша: маркеру — эта нота; двойной тап той же клавиши — маркер без ноты (пустой флажок:
    /// сэмпл на ноты не нарезает, только случайная нарезка). true — клавиша ушла маркеру (флажок держат, не двигая).
    func assignHeldSlice(_ note: Int) -> Bool {
        guard editorOpen, let idx = heldFlag, !editorKey.isEmpty else { return false }
        let key = editorKey
        let now: Double = Date.timeIntervalSinceReferenceDate
        let last = flagKeyTap
        if last.idx == idx && last.note == note && now - last.t < 0.35 {
            flagKeyTap = (-1, -1, 0)
            flagUsed = true
            refusedFlag = (-1, 0)
            editTrack { t in t.clearSliceNote(key, idx) }
            return true
        }
        flagKeyTap = (idx, note, now)
        let notes = editorMarkNotes
        var ok = false
        flagUsed = true
        editTrack { t in ok = t.setSliceNote(key, idx, note: note, notes: notes) }
        if !ok {
            // Нота уже у другого маркера — не назначается: флажок на 0,5 с красный.
            refusedFlag = (idx, Date.timeIntervalSinceReferenceDate + 0.5)
            Later.run(0.5) {
                self.refusedFlag = (-1, 0)
            }
        }
        return true
    }

    /// Удержание флажка idx: через 0,5 с (если его всё ещё держат, не двигая) — роли куска в строке редактора.
    func holdFlag(_ idx: Int) {
        flagUsed = false
        heldFlag = idx
        roleFlag = nil
        flagHoldId += 1
        let id: Int = flagHoldId
        Later.run(0.5) {
            if self.flagHoldId == id && self.heldFlag == idx { self.roleFlag = idx }
        }
    }

    /// Флажок отпустили или повели: ролей в строке больше нет.
    func releaseFlag() {
        heldFlag = nil
        roleFlag = nil
        flagHoldId += 1
    }

    /// Роль маркера, который держат (строка редактора: LOW, MID, HIGH, LONG); тап по выбранной — снять. Одна запись UNDO.
    func setHeldSliceRole(_ r: SliceRhythm.Role) {
        guard editorOpen, let idx = roleFlag, !editorKey.isEmpty else { return }
        let key = editorKey
        let marks = editorMarks
        guard idx < marks.count else { return }
        let cur: SliceRhythm.Role? = SliceRhythm.role(marks[idx].role)
        flagUsed = true
        editTrack { t in t.setSliceRole(key, idx, role: cur == r ? nil : r) }
    }

    /// Роль маркера, который держат (nil — не держат или без роли).
    var heldSliceRole: SliceRhythm.Role? {
        guard let idx = roleFlag, idx < editorMarks.count else { return nil }
        return SliceRhythm.role(editorMarks[idx].role)
    }

    func setSliceMap(_ m: SliceMap) {
        updateSettings { s in s.sliceMap = m }
        publishAudio()
    }

    // MARK: — живые ноты (клавиатура)

    func liveNoteOn(track t: Int, notes: [Int], id: Int, velocity: Double) {
        ensureAudio()
        let v: Float = settings.velocity ? Float(velocity) : 1
        // Сверху вниз: корень аккорда — последним. Монофонический движок оставляет последнюю ноту, а при нехватке
        // голосов крадутся первые — так звучит корень и ближние к нему ноты.
        for n in notes.reversed() { audio.core.events.push(.noteOn(track: t, note: n, id: id, velocity: v)) }
    }

    func liveNoteOff(track t: Int, id: Int) {
        audio.core.events.push(.noteOff(track: t, id: id))
    }

    // MARK: — микшер (MIX)

    /// Ручка громкости дорожки slot (MIX): подпись — имя дорожки; несуществующая — nil (серая).
    func mixParam(_ slot: Int) -> ParamDef? {
        guard slot < project.tracks.count else { return nil }
        let base = Params.mixGrid[slot]
        return ParamDef(id: base.id, label: project.tracks[slot].name, min: base.min, max: base.max, def: base.def,
                        format: base.format)
    }

    /// Mute и solo — без UNDO (решение пользователя 9.11): UNDO / REDO их не меняет (AppModel.restore).
    func toggleMute(_ i: Int) {
        guard i < project.tracks.count else { return }
        mutatePlay({ p in
            p.tracks[i].mute.toggle()
            if p.tracks[i].mute { p.tracks[i].solo = false }
        }, publish: true)
    }

    func toggleSolo(_ i: Int) {
        guard i < project.tracks.count else { return }
        mutatePlay({ p in
            p.tracks[i].solo.toggle()
            if p.tracks[i].solo { p.tracks[i].mute = false }
        }, publish: true)
    }

    /// Двойной тап по ручке громкости — меню дорожки; по серой — ADD TRACK.
    func openTrackMenu(_ slot: Int) {
        if slot < project.tracks.count {
            trackMenu = TrackMenuState(slot: slot, add: false)
        } else if project.canAddTrack {
            trackMenu = TrackMenuState(slot: slot, add: true)
        }
    }

    /// ADD TRACK: новая дорожка сразу играет свой пустой клип (решение пользователя) — при игре
    /// с ближайшей границы, как тап по ячейке, без игры — запустится со стартом.
    func addTrack() {
        let kd: KnobDefaults = knobDefaults
        edit { p in
            p.addTrack()
            if let last = p.tracks.indices.last { kd.apply(to: &p.tracks[last]) }
        }
        let i: Int = project.tracks.count - 1
        guard i >= 0, project.tracks[i].clipFilled(newTrackRow) else { return }
        queueClip(i, newTrackRow)
    }

    /// Строка клипа новой дорожки: играющая строка, иначе — ячейка, которую играет больше всего дорожек, иначе 1-я.
    private var newTrackRow: Int {
        if playing && live.sceneRow >= 0 && !isPrev(live.sceneRow) { return live.sceneRow }
        var count: [Int: Int] = [:]
        for t in project.tracks where !t.stopped && !t.blank && !isPrev(t.slot) { count[t.slot, default: 0] += 1 }
        let best: Int? = count.max { a, b in a.value < b.value || (a.value == b.value && a.key > b.key) }?.key
        return best ?? 0
    }

    func copyTrack(_ i: Int) {
        guard i < project.tracks.count else { return }
        trackClipboard = project.tracks[i]
        hasTrackClip = true
    }

    /// PASTE: только настройки дорожки (звук, ручки, EQ, папка, громкость), имя и паттерны — свои.
    func pasteTrack(_ i: Int) {
        guard let c = trackClipboard else { return }
        edit { p in p.pasteTrack(i, c) }
        if i == selectedTrack {
            heldSteps.removeAll()
            viewPage = min(viewPage, seq.pages.count - 1)
        }
    }

    func deleteTrack(_ i: Int) {
        guard project.canDeleteTrack(i) else { return }
        let sel = selectedTrack
        let n: Int = project.tracks.count - 1
        // Выбор — до правки: правка сразу пересчитывает звук, и выбранная дорожка должна уже существовать.
        let next: Int = max(0, min(n - 1, sel > i ? sel - 1 : sel))
        if next != sel { selectTrackIndex(next) }
        edit { p in p.deleteTrack(i) }
        forgetTrackCaches()
        if next != sel { selectTrackIndex(next) }
    }

    /// Удаление и перестановка дорожек (16.11): данные по номеру дорожки (анализ MIX — FREQ, MASK, LOUD; кэш стерео
    /// метра; таблицы WTABLE до готовности) сдвинулись — сбросить, иначе полосы и номер мешающей у чужих дорожек.
    func forgetTrackCaches() {
        mixAn.reset()
        stereoCache.removeAll()
        heldTables.removeAll()
    }

    func renameTrack(_ i: Int, _ name: String) {
        edit { p in p.renameTrack(i, name) }
    }

    func beginTrackRename(_ index: Int) {
        guard channel == .mix, project.tracks.indices.contains(index) else { return }
        finishTrackRename()
        renameDraft = project.tracks[index].name
        renaming = project.tracks[index].id
    }

    func finishTrackRename() {
        guard let id = renaming else { return }
        renaming = nil
        if let index = project.tracks.firstIndex(where: { $0.id == id }) {
            renameTrack(index, renameDraft)
        }
    }

    /// Перестановка в MIX: выбранная дорожка остаётся выбранной.
    func moveTrack(_ from: Int, _ to: Int) {
        let id = track.id
        edit { p in p.moveTrack(from, to) }
        forgetTrackCaches()
        // Во время игры ход дорожек переезжает с ними — сдвинутые играют дальше без паузы.
        if playing {
            audio.core.events.push(.moveTrack(from: from, to: to))
            live.moveTrack(from, to)
        }
        if let k = project.tracks.firstIndex(where: { $0.id == id }) { selectTrackIndex(k) }
    }

    // MARK: — страницы

    /// Перенос страницы (удержание миниатюры и протягивание); открыта — перенесённая.
    func movePage(_ from: Int, _ to: Int) {
        editSeq { t in t.movePage(from, to) }
        viewPage = min(to, seq.pages.count - 1)
        heldSteps.removeAll()
    }
}
