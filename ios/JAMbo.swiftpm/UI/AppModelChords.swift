import Core
import Foundation

// Режим CHORD: случайная прогрессия (SHIFT + CHORD) — запись аккордов в выбранные страницы открытого паттерна; на
// ударном движке (KICK, SNARE, HAT, CLAP, PERC) — случайный ритм стиля дорожки (DrumRhythm), на нарезанном сэмпле
// (SETTINGS → RANDOM → SAMPLES) — случайный рисунок кусков (SliceRhythm); стили — в окне CHORD.

extension AppModel {
    /// Тап по CHORD: с SHIFT — случайная прогрессия (режим не меняется), иначе — вкл./выкл. режима. Кнопка RANDOM
    /// (ударная при DRUMS, нарезанная дорожка) — моментальная: тап сразу пишет случайный ритм, без SHIFT.
    func chordTap() {
        if randomButton {
            if settings.randomStepsAll {
                writeEnsemble()
            } else if drumTrack {
                writeRandomDrums()
            } else {
                writeRandomSlices()
            }
            return
        }
        if shiftHeld && settings.randomStepsAll {
            // STEPS ALL TRACKS: партии сразу на всех дорожках (AppModelEnsemble).
            writeEnsemble()
        } else if shiftHeld {
            // SETTINGS → RANDOM: выключенный DRUMS или CHORDS — ничего.
            if drumTrack {
                if settings.randomDrums { writeRandomDrums() }
            } else if sliceTrack {
                writeRandomSlices()
            } else if settings.randomChords {
                writePart(arpMode ? .arp : melodyRole)
            }
        } else if arpMode {
            toggleArp()
        } else {
            toggleChord()
        }
    }

    /// Дорожка с ударным движком (KICK, SNARE, HAT, CLAP, PERC): у CHORD — стили ритма вместо типов аккорда.
    var drumTrack: Bool {
        guard channel == .track else { return false }
        return drumRoleOf(track) != nil
    }

    /// DRUM STEP PAINT (17.11): ударный движок (KICK, SNARE, HAT, CLAP, PERC) или сэмпл (одиночные удары — хэты,
    /// перкуссия по любому имени файла); синты — длинная нота.
    var paintTrack: Bool {
        guard channel == .track else { return false }
        let t: Track = track
        if drumRoleOf(t) != nil { return true }
        return !t.sample.isEmpty && SynthKey.engine(t.sample) == nil
    }

    /// Дорожка с нарезанным сэмплом при SETTINGS → RANDOM → SAMPLES: у CHORD — RANDOM и стили, как у ударной.
    var sliceTrack: Bool {
        guard channel == .track, settings.randomSamples else { return false }
        return drumRoleOf(track) == nil && track.hasCuts
    }

    /// У кнопки CHORD — стили вместо типов аккорда (ударная или нарезанная дорожка; в режиме ARP — направления).
    var styleTrack: Bool { return drumTrack || sliceTrack }

    /// Кнопка в режиме RANDOM (не ARP; ударная при DRUMS или нарезанная дорожка): моментальная — горит, пока
    /// нажата, тап пишет случайный ритм; режима аккордов у неё нет.
    var randomButton: Bool {
        if arpMode { return false }
        return (drumTrack && settings.randomDrums) || sliceTrack
    }

    /// Режим аккордов клавиш выбранной дорожки (у кнопки RANDOM — нет).
    var chordOn: Bool {
        return chordEnabled(track: selectedTrack)
    }

    /// MIDI может играть дорожку, которая сейчас не выбрана. Режим берётся с дорожки назначения.
    func chordEnabled(track i: Int) -> Bool {
        guard project.tracks.indices.contains(i), chordMode[i], !project.tracks[i].arp.mode else { return false }
        let t = project.tracks[i]
        if drumRoleOf(t) != nil { return !settings.randomDrums }
        return !settings.randomSamples || !t.hasCuts
    }

    /// Слово на кнопке CHORD: ARP — в режиме ARP; RANDOM — на ударной (при DRUMS) и нарезанной дорожке.
    var chordWord: String {
        if arpMode { return "ARP" }
        return randomButton ? "RANDOM" : "CHORD"
    }

    /// Стиль ритма (хранится в проекте, одна запись UNDO) — всем дорожкам проекта (решение 4.11): и тем, что
    /// станут ударными или нарезанными позже (смена звука, маркеры, SAMPLES, ARP).
    func setDrumStyle(_ k: Int) {
        let v: Int = DrumRhythm.styleIndex(k)
        edit { p in
            for i in p.tracks.indices { p.tracks[i].drumStyle = v }
        }
    }

    /// Стиль проекта — под словом RANDOM.
    var drumGrooveName: String {
        return DrumRhythm.styles[DrumRhythm.styleIndex(track.drumStyle)]
    }

    /// Окно и MIDI CHORD TYPE n: на ударной дорожке — стиль, в режиме ARP — направление, иначе — тип аккорда.
    func chooseChordType(_ k: Int) {
        if arpMode {
            setArpDir(k)
        } else if styleTrack {
            setDrumStyle(k)
        } else {
            setChordKind(k)
        }
    }

    /// Подписи окна CHORD и под словом на кнопке: стили, направления арпеджио или типы аккорда.
    var chordTypeNames: [String] {
        if arpMode { return Arp.dirs }
        return styleTrack ? DrumRhythm.styles : Scales.chordKinds
    }

    /// Номер выбранного типа (на ударной дорожке — стиля, в ARP — направления).
    var chordTypeIndex: Int {
        if arpMode { return track.arp.dir }
        return styleTrack ? track.drumStyle : chordKind[selectedTrack]
    }

    /// Подписи клавиш в режиме CHORD: аккорд и римская ступень («Em · i»), второй строкой — нижняя нота аккорда с
    /// октавой («E3»; 8.11 — октаву видно и в режиме CHORD).
    func chordKeyLabel(_ k: Int) -> String {
        let label: String = Chords.keyLabel(scale: project.scale, root: project.root, octave: octave, degree: k,
                                            kind: chordKind[selectedTrack])
        return label + "\n" + Params.noteName(keyNote(k))
    }

    /// Выбранные страницы открытого паттерна (playFrom…playTo); вне их — открытая страница.
    var chordPages: ClosedRange<Int> {
        let t: Track = track
        let last: Int = t.pages.count - 1
        if t.playFrom >= 0 && t.playFrom <= t.playTo && t.playTo <= last { return t.playFrom...t.playTo }
        let v: Int = max(0, min(viewPage, last))
        return v...v
    }

    /// Роль выбранной дорожки для случайной партии (MelodyRhythm.role): звук, октава клавиатуры, CHORD, ARP.
    var melodyRole: MelodyRhythm.Role {
        let auto: MelodyRhythm.Role = MelodyRhythm.role(sample: track.sample, name: project.files[track.sample] ?? "",
                                                        octave: octave, chord: chordMode[selectedTrack], arp: arpMode)
        return MelodyRhythm.role(auto, part: partTypeOf(selectedTrack), chord: chordMode[selectedTrack])
    }

    /// Тип партии дорожки i, выбранный в окне CHORD (−1 — сам; при выключенном SHOW PART TYPE — всегда сам).
    func partTypeOf(_ i: Int) -> Int {
        if !settings.showPartType || i < 0 || i >= partType.count { return -1 }
        return partType[i]
    }

    /// Раздел PART в окне CHORD: при SHOW PART TYPE, на мелодической дорожке (не ударной, не нарезанной, не ARP).
    var partColumnShown: Bool {
        return settings.showPartType && !arpMode && !styleTrack && !drumTrack && channel == .track
    }

    /// Тап по BASS, LEAD, PAD: выбор типа партии дорожки; тап по уже выбранному — снова сам.
    func choosePartType(_ k: Int) {
        let i: Int = selectedTrack
        if i < 0 || i >= partType.count { return }
        partType[i] = partType[i] == k ? -1 : k
    }

    /// Ударная роль дорожки: движок или сэмпл (без нарезки) по имени файла.
    func drumRoleOf(_ t: Track) -> DrumRhythm.Role? {
        return t.drumRoleBy(name: project.files[t.sample])
    }

    /// Нота случайного ритма: у движка — корневая в октаве oct; у сэмпла (и кусков нарезки) — корневая гаммы проекта,
    /// ближайшая к C3 (от −6 до +5 полутонов). 18.11, решение пользователя: ноты — по гамме и корневой проекта, без
    /// подстройки под высоту сэмпла (иначе нота вне гаммы не видна в пианоролле); тон сэмпла меняют вручную.
    func drumNote(_ t: Track, octave oct: Int) -> Int {
        if SynthKey.engine(t.sample) != nil { return Scales.baseNote(root: project.root, octave: oct) }
        return Params.sampleRoot + Scales.wrap(project.root + 6, 12) - 6
    }

    /// Корневая нота случайной партии дорожки t: корневая проекта (18.11 — и у сэмпла, без подстройки под его высоту).
    func randomRoot(_ t: Track) -> Int {
        return project.root
    }

    /// SHIFT + CHORD: партия выбранной роли на выбранных страницах.
    func writePart(_ role: MelodyRhythm.Role) {
        guard channel == .track else { return }
        let range = chordPages
        let root = randomRoot(track)
        let oct = octave
        let single = !chordMode[selectedTrack]
        let bpm = project.bpm
        guard let style = MelodyRhythm.partStyle(track.drumStyle, bpm: bpm) else {
            writeTechno(.part(role: role, octave: oct, root: root, single: single), pages: range)
            return
        }
        var g = SystemRandomNumberGenerator()
        let scale = project.scale
        let fresh = role == .pad || role == .keys || role == .arp
        let last = lastRandomProgression
        let degrees = !fresh && last != nil ? last ?? [1]
            : MelodyRhythm.styleProgression(style, scale: scale, avoid: last, using: &g)
        lastRandomProgression = degrees
        let kind = MelodyRhythm.styleKind(style, using: &g)
        let swing = settings.randomSwing && role != .pad && role != .arp
        let kicks = project.kickGrid(pages: range, style: style)
        editTrack { t in
            t.writePart(role, style: style, pages: range, degrees: degrees, kind: kind, scale: scale, root: root,
                        octave: oct, kicks: kicks, single: single, using: &g)
            if swing { t.params["swing"] = DrumRhythm.swing(t.drumStyle, bpm: bpm) }
        }
    }

    /// Случайный ритм ударного движка выбранной дорожки (KICK, SNARE, HAT, CLAP, PERC) на выбранные страницы: по
    /// длинам страниц (короткая — своей длиной), нота — корневая в октаве клавиатуры; на все дорожки сразу — STEPS ALL
    /// TRACKS (writeEnsemble). AUTO SWING — Swing дорожки по стилю. Одна запись UNDO.
    func writeRandomDrums() {
        guard channel == .track, let role = drumRoleOf(track) else { return }
        if MelodyRhythm.isTechno(style: track.drumStyle, bpm: project.bpm) {
            writeTechno(.drums(note: drumNote(track, octave: octave), role: role), pages: chordPages)
            return
        }
        let range: ClosedRange<Int> = chordPages
        var g = SystemRandomNumberGenerator()
        let id: Int = track.id
        let avoid: [Int]? = lastRandomDrums[id]
        let note: Int = drumNote(track, octave: octave)
        let bpm: Double = project.bpm
        let swing: Bool = settings.randomSwing
        var steps: [Int]? = nil
        editTrack { t in
            steps = t.writeRandomDrums(pages: range, note: note, bpm: bpm, avoid: avoid, role: role, using: &g)
            if swing { t.params["swing"] = DrumRhythm.swing(t.drumStyle, bpm: bpm) }
        }
        lastRandomDrums[id] = steps
    }

    /// Случайный рисунок нарезанного сэмпла выбранной дорожки на выбранные страницы (SliceRhythm): куски —
    /// от маркера до следующего, длина в шагах по темпу (с WARP — по долям карты), ноты — как у маркеров.
    /// Одна запись UNDO; рисунок не повторяет прошлый рисунок дорожки.
    func writeRandomSlices() {
        guard sliceTrack else { return }
        let key: String = track.sample
        guard let d = sample(key) else { return }
        let cut = slicePieces(key, d)
        let pieces: [SliceRhythm.Piece] = cut.pieces
        if pieces.isEmpty { return }
        if MelodyRhythm.isTechno(style: track.drumStyle, bpm: project.bpm) {
            writeTechno(.slices(pieces: pieces, cuts: cut.cuts, note: drumNote(track, octave: octave)),
                        pages: chordPages)
            return
        }
        let range: ClosedRange<Int> = chordPages
        let id: Int = track.id
        var g = SystemRandomNumberGenerator()
        let avoid: [Int]? = lastRandomDrums[-1 - id]
        var code: [Int]? = nil
        let cuts: [Int: SliceRhythm.Cut] = cut.cuts
        let bpm: Double = project.bpm
        let swing: Bool = settings.randomSwing
        let note: Int = drumNote(track, octave: octave)
        editTrack { t in
            code = t.writeRandomSlices(pieces, pages: range, avoid: avoid, cuts: cuts, bpm: bpm, cutNote: note, using: &g)
            if swing { t.params["swing"] = DrumRhythm.swing(t.drumStyle, bpm: bpm) }
        }
        lastRandomDrums[-1 - id] = code
    }

    /// Куски нарезки сэмпла key дорожки (SliceRhythm.pieces): по маркерам с нотой, без них — по меткам без ноты
    /// (отрезки — в cuts); длина в шагах — с включённым WARP по долям карты меток, иначе по времени в темпе проекта.
    /// t и oct — дорожка и её октава клавиатуры (по умолчанию — выбранная).
    func slicePieces(_ key: String, _ d: SampleData, track tr: Track? = nil,
                     octave oc: Int? = nil) -> (pieces: [SliceRhythm.Piece], cuts: [Int: SliceRhythm.Cut]) {
        let t: Track = tr ?? track
        let marks: [SliceMark] = t.sliceMarks(key)
        let notes: [Int] = Slices.notes(marks, map: settings.sliceMap, scale: project.scale, root: project.root,
                                        octave: oc ?? octave)
        let info: WarpInfo? = t.warps[key]
        let frames: Double = Double(max(1, d.frames))
        var warp: WarpMap? = nil
        if (t.params[Params.rateModeId] ?? 0) >= 0.5 {
            let wi = info ?? WarpInfo()
            let detected = warpDetectedBpm(d, info: wi)
            if let bpm = WarpMap.sourceBpm(wi, detected: detected) {
                warp = WarpMap(wi.isOff ? WarpInfo() : wi, frames: d.frames, bpm: bpm)
            }
        }
        let stepSec: Double = 15 / max(1, project.bpm)
        let dur: Double = d.duration
        return SliceRhythm.pieces(marks, notes: notes) { a, b in
            if let w = warp { return (w.beat(b * frames) - w.beat(a * frames)) * 4 }
            return (b - a) * dur / stepSec
        }
    }

    /// Октава клавиатуры дорожки i (у каждой своя).
    func octaveOf(_ i: Int) -> Int {
        guard i >= 0 && i < project.tracks.count else { return Scales.octaveDef }
        return min(project.tracks[i].keyOctave, topOctave)
    }
}
