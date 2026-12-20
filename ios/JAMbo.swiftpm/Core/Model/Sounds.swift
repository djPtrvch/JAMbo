import Foundation

// Звук дорожки: папка звуков (стрелки ◀ ▶), свой звук шага, маркеры нарезки сэмпла.
// Пресеты синта в папке — S11b (SynthPreset).

/// Папка дорожки: сэмплы и пресеты синта, номер звучащего (−1 — нет).
public struct Folder: Codable, Equatable, Sendable {
    public var items: [FolderItem] = []
    public var index: Int = -1

    /// Ключи сэмплов папки (без пресетов).
    public var sampleKeys: [String] { return items.compactMap { $0.sample } }

    public init(items: [FolderItem] = [], index: Int = -1) {
        self.items = items
        self.index = index
    }
}

/// Маркер нарезки: доля длины сэмпла 0…1 и нота (nil — по порядку, SLICE NOTES).
public struct SliceMark: Codable, Equatable, Sendable {
    public var at: Double
    public var note: Int?
    /// Роль куска для случайной нарезки (SliceRhythm.Role: KICK, SNARE, HAT, PERC, BASS, LEAD, PAD; 0…3 — прежние LOW, MID, HIGH, LONG); nil — без роли.
    public var role: Int?
    /// Маркер без ноты (пустой флажок; удержание флажка + двойной тап клавиши; решение пользователя 3.11): только для случайной нарезки — сэмпл не
    /// нарезается на ноты и транспонируется клавишами, как без маркеров. nil — маркер с нотой.
    public var free: Bool?

    public init(at: Double, note: Int? = nil, role: Int? = nil, free: Bool? = nil) {
        self.at = at
        self.note = note
        self.role = role
        self.free = free == true ? true : nil
    }

    public var isFree: Bool { return free == true }
}

/// SETTINGS → SAMPLER → SLICE NOTES: ноты маркеров по порядку — хроматически или по гамме.
public enum SliceMap: String, Codable, Sendable {
    case chromatic
    case scale
}

extension Track {
    /// Добавить звуки в папку (уже лежащий там сэмпл не повторяется, пресет — добавляется); номер первого (−1 — пусто).
    @discardableResult
    public mutating func addItems(_ items: [FolderItem]) -> Int {
        var first = -1
        for it in items {
            var k: Int = -1
            if let key = it.sample { k = folder.items.firstIndex(where: { $0.sample == key }) ?? -1 }
            if k < 0 {
                folder.items.append(it)
                k = folder.items.count - 1
            }
            if first < 0 { first = k }
        }
        if first >= 0 { folder.index = first }
        return first
    }

    /// Звук из папки на дорожку: пресет — движок, его ручки и таблица.
    public mutating func applyItem(_ it: FolderItem) {
        guard let p = it.preset else {
            // Прежняя папка (строки): ключ звука как есть.
            sample = it.sample ?? ""
            return
        }
        sample = p.sound
        for id in SynthPreset.params {
            if let v = p.value(id) { params[id] = v }
        }
        if let t = p.table { table = t }
        if let g = p.grain { grain = g }
        // Пресет с модуляцией: ручки LFO/ENV и назначения на ручки звука — его (назначения на FX — у проекта).
        if let m = p.mods {
            for (id, v) in m { params[id] = v }
        }
        if let a = p.assigns { assigns = a }
    }

    /// Загруженные файлы — в папку, первый звучит на дорожке.
    public mutating func addSamples(_ keys: [String]) {
        let at = addItems(keys.map { FolderItem(sample: $0) })
        if at >= 0 { applyItem(folder.items[at]) }
    }

    /// Файлы для зажатых шагов: в папку, не меняя звук дорожки.
    public mutating func addSamplesQuiet(_ keys: [String]) {
        let index = folder.index
        addItems(keys.map { FolderItem(sample: $0) })
        if index >= 0 { folder.index = index }
    }

    /// Библиотека: в папке дорожки — только эти звуки, первый звучит.
    public mutating func setFolder(_ items: [FolderItem]) {
        guard let first = items.first else { return }
        folder = Folder(items: items, index: 0)
        applyItem(first)
    }

    /// Таблица WTABLE в папке дорожки: пресет только с движком и таблицей (без ручек — при переключении стрелками ручки
    /// синта остаются), имя — имя таблицы. Дорожка не WTABLE — nil.
    public static func tableItem(_ t: Track, _ key: String, _ name: String) -> FolderItem? {
        guard SynthKey.engine(t.sample) == 19 else { return nil }
        return FolderItem(preset: SynthPreset(name: name, sound: t.sample, params: [:], table: key))
    }

    /// Пул SOURCE использует папку пресетов без параметров, как WTABLE.
    @discardableResult
    public mutating func setGrainSources(_ sources: [(key: String, name: String)]) -> Bool {
        guard SynthKey.engine(sample) == Jambo.granular else { return false }
        var seen = Set<String>()
        var items: [FolderItem] = []
        for source in sources where !source.key.isEmpty && seen.insert(source.key).inserted {
            items.append(FolderItem(preset: SynthPreset(name: source.name, sound: sample, params: [:], grain: source.key)))
        }
        guard !items.isEmpty else { return false }
        setFolder(items)
        return true
    }

    /// Пресет из синта дорожки; у сэмпла — nil.
    public func preset(named name: String) -> SynthPreset? {
        guard let e = SynthKey.engine(sample) else { return nil }
        var p: [String: Double] = [:]
        for id in SynthPreset.params {
            if (id == SubShape.id && e != Jambo.sub) || (AnalogMod.ids.contains(id) && e != Jambo.analog) { continue }
            p[id] = params[id] ?? Params.byId[id]?.def ?? 0
        }
        // WTABLE (движок 19) — с таблицей дорожки, GRANULAR — с сэмплом.
        let wt: String? = e == 19 ? table : nil
        let gr: String? = e == Jambo.granular ? grain : nil
        var preset = SynthPreset(name: name, sound: sample, params: p, table: wt, grain: gr)
        // Модуляция (14.11): ручки LFO/ENV и назначения на ручки звука.
        var m: [String: Double] = [:]
        for id in Params.modIds + Params.lfoSyncIds { m[id] = params[id] ?? Params.byId[id]?.def ?? 0 }
        preset.mods = m
        preset.assigns = assigns
        return preset
    }

    /// Имя пресета, если звук дорожки — пресет из её папки ("" — нет).
    public var presetName: String {
        guard folder.index >= 0 && folder.index < folder.items.count,
              let p = folder.items[folder.index].preset, p.sound == sample else { return "" }
        return p.name
    }

    /// Стрелки: соседний звук папки на дорожку.
    public mutating func stepFolder(_ dir: Int) {
        let n = folder.items.count
        if n == 0 { return }
        if folder.index < 0 {
            folder.index = dir > 0 ? 0 : n - 1
        } else {
            folder.index = ((folder.index + dir) % n + n) % n
        }
        applyItem(folder.items[folder.index])
    }

    /// Номер звука шага в папке или −1.
    public func stepItemIndex(_ s: Step) -> Int {
        guard let snd = s.sound else { return -1 }
        return folder.items.firstIndex(where: { $0.key == snd }) ?? -1
    }

    /// Сменился звук шага — p-lock прежнего пресета звука убираются.
    static func dropSoundLocks(_ s: inout Step) {
        for k in s.soundLocks ?? [] { s.locks[k] = nil }
        s.soundLocks = nil
    }

    /// Зажат шаг + стрелка: шагу — соседний звук папки (от звука шага, а если его нет — от звука дорожки).
    public mutating func stepFolderOnSteps(_ indices: [Int], _ dir: Int) {
        let n = folder.items.count
        if n == 0 { return }
        for i in indices {
            guard let s = step(i) else { continue }
            let cur = stepItemIndex(s)
            let base = cur >= 0 ? cur : folder.index
            let k = base < 0 ? (dir > 0 ? 0 : n - 1) : ((base + dir) % n + n) % n
            let it: FolderItem = folder.items[k]
            withStep(i) { st in
                Track.dropSoundLocks(&st)
                st.sound = it.key
                // У пресета — ещё и p-lock его ручек (не ручные: шаг из-за них не жёлтый).
                if let p = it.preset {
                    let ids: [String] = SynthPreset.params.filter { p.value($0) != nil }
                    for id in ids { st.locks[id] = p.value(id) }
                    st.soundLocks = ids
                }
            }
        }
    }

    /// Снять сэмпл-локи (свой сэмпл шага) во всех клипах дорожки: шаги играют звук дорожки своей нотой.
    /// Пресет-локи (свой синт шага, «mi:…») остаются.
    public mutating func clearSampleLocks() {
        for k in 0..<clips.count {
            guard var c = clips[k] else { continue }
            var changed = false
            for p in 0..<c.pages.count {
                for s in 0..<c.pages[p].count {
                    guard let snd = c.pages[p][s].sound, !snd.contains(":") else { continue }
                    Track.dropSoundLocks(&c.pages[p][s])
                    c.pages[p][s].sound = nil
                    changed = true
                }
            }
            if changed { clips[k] = c }
        }
    }

    /// Свой звук шагов (nil — снова звук дорожки).
    public mutating func setStepSound(_ indices: [Int], _ key: String?) {
        for i in indices where step(i) != nil {
            withStep(i) { st in
                Track.dropSoundLocks(&st)
                st.sound = key
            }
        }
    }

    /// Позиция для подписи между стрелками: номер (с 1) и всего; held — зажатый шаг (его звук).
    public func folderPos(held: Int?) -> (Int, Int) {
        if let h = held, let s = step(h), s.sound != nil { return (stepItemIndex(s) + 1, folder.items.count) }
        return (folder.index + 1, folder.items.count)
    }

    /// CLEAR в редакторе: сэмпл убирается с дорожки и из её папки (дорожка без звука).
    public mutating func clearSample() {
        if let k = folder.items.firstIndex(where: { $0.sample == sample }) {
            folder.items.remove(at: k)
            folder.index = -1
        }
        sample = ""
    }

    /// Отредактированная копия (TRIM, NORMALIZE, MONO) или запись встаёт на место прежнего сэмпла (и в папке).
    public mutating func replaceSample(_ old: String, _ new: String) {
        if let k = folder.items.firstIndex(where: { $0.sample == old }) {
            folder.items[k] = FolderItem(sample: new)
            folder.index = k
        } else {
            addItems([FolderItem(sample: new)])
        }
        sample = new
    }

    /// REC: был на дорожке сэмпл — запись встаёт на его место (и в папке), так повторная
    /// запись перезаписывает прежнюю; не было (пусто, синт или сэмпла нет в папке) — добавляется в папку и звучит.
    public mutating func addRecordedSample(_ key: String) {
        let old: String = sample
        if !old.isEmpty && SynthKey.engine(old) == nil,
           let k = folder.items.firstIndex(where: { $0.sample == old }) {
            folder.items[k] = FolderItem(sample: key)
            folder.index = k
            sample = key
            return
        }
        addSamples([key])
    }

    // MARK: — маркеры нарезки

    public func sliceMarks(_ key: String) -> [SliceMark] {
        if key.isEmpty { return [] }
        return slices[key] ?? []
    }

    mutating func putMarks(_ key: String, _ m: [SliceMark]) {
        slices[key] = m.isEmpty ? nil : m
    }

    /// Новый маркер на доле at (нота — по порядку); free — маркер без ноты.
    public mutating func addSlice(_ key: String, at: Double, free: Bool = false) {
        var m = sliceMarks(key)
        m.append(SliceMark(at: Swift.min(1, Swift.max(0, at)), free: free))
        m.sort { $0.at < $1.at }
        putMarks(key, m)
    }

    public mutating func deleteSlice(_ key: String, _ idx: Int) {
        var m = sliceMarks(key)
        guard idx >= 0 && idx < m.count else { return }
        m.remove(at: idx)
        putMarks(key, m)
    }

    /// Сдвинуть маркер между соседями (gap — наименьший зазор, доля).
    public mutating func moveSlice(_ key: String, _ idx: Int, at: Double, gap: Double) {
        var m = sliceMarks(key)
        guard idx >= 0 && idx < m.count else { return }
        let lo: Double = idx > 0 ? m[idx - 1].at + gap : 0
        let hi: Double = idx < m.count - 1 ? m[idx + 1].at - gap : 1
        m[idx].at = Swift.min(hi, Swift.max(lo, at))
        putMarks(key, m)
    }

    /// Назначить маркеру ноту (метка без ноты становится маркером с нотой); false — нота уже у другого маркера.
    public mutating func setSliceNote(_ key: String, _ idx: Int, note: Int, notes: [Int]) -> Bool {
        var m = sliceMarks(key)
        guard idx >= 0 && idx < m.count else { return false }
        for (k, n) in notes.enumerated() where k != idx && n == note { return false }
        m[idx].note = note
        m[idx].free = nil
        putMarks(key, m)
        return true
    }
}

extension Track {
    /// Маркер без ноты (удержание флажка + двойной тап клавиши): нота снята, сэмпл маркером на ноты не нарезается.
    public mutating func clearSliceNote(_ key: String, _ idx: Int) {
        var m = sliceMarks(key)
        guard idx >= 0 && idx < m.count else { return }
        m[idx].note = nil
        m[idx].free = true
        putMarks(key, m)
    }
}

public enum Slices {
    /// «Нота» метки без ноты в Slices.notes.
    public static let noNote: Int = -1

    /// ПРОБА (3.11, решение пользователя «попробую, не понравится — перейдём на другой вариант»): ноты маркеров по
    /// порядку — всегда от корневой ноты 3-й октавы, не от октавы клавиатуры (стрелки ▲ ▼ и переоткрытие проекта
    /// их не сдвигают; шаги не замолкают). Прежнее поведение (от первой клавиши клавиатуры) — fixedOctave = nil.
    /// Другие варианты на случай отказа: хранить октаву клавиатуры дорожки в проекте; закреплять ноты маркерам при
    /// записи шагов. Учёт проб — docs/TRIALS.md.
    public static let fixedOctave: Int? = 3

    /// Нота по порядку маркера idx — от первой клавиши клавиатуры (корневая нота его октавы; решение
    /// пользователя): CHROMATIC — по полутону, SCALE — клавиши клавиатуры по порядку (ступени гаммы).
    public static func note(_ idx: Int, map: SliceMap, scale: Int, root: Int, octave: Int = 3) -> Int {
        if map != .scale { return Scales.baseNote(root: root, octave: octave) + idx }
        return Scales.note(scale: scale, root: root, octave: octave, degree: idx)
    }

    /// Ноты маркеров: назначенная — как есть; остальные — по порядку, занятая нота пропускается; у меток без ноты —
    /// noNote (номер по порядку они не занимают).
    public static func notes(_ m: [SliceMark], map: SliceMap, scale: Int, root: Int, octave keys: Int = 3) -> [Int] {
        // Проба: октава — fixedOctave (3), иначе — октава клавиатуры.
        let octave: Int = fixedOctave ?? keys
        var taken = Set<Int>()
        for v in m where !v.isFree { if let n = v.note { taken.insert(n) } }
        var j = 0
        var out: [Int] = []
        for v in m {
            if v.isFree {
                out.append(noNote)
                continue
            }
            if let n = v.note {
                j += 1
                out.append(n)
                continue
            }
            while taken.contains(note(j, map: map, scale: scale, root: root, octave: octave)) { j += 1 }
            out.append(note(j, map: map, scale: scale, root: root, octave: octave))
            j += 1
        }
        return out
    }
}
