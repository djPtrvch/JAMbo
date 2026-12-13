import Foundation

/// Имена кнопок — целей MIDI (S13b). Кнопка AUTO заменена на ROLL (пианоролл, решение
/// пользователя); ячейки и строки сетки паттернов — по месту в окне строк 1–8.
enum MidiButtons {
    static let bpm = "BPM"
    /// Регулятор громкости на измерителе справа (как ручка; дорожка — выбранная, при MIX и MST — выход).
    static let level = "LEVEL"
    /// Кроссфейдер перехода MIX (0 — старый проект, 1 — новый).
    static let xfader = "XFADER"
    /// Цели с непрерывным значением (маппятся как ручка).
    static let continuous: [String] = [bpm, level, xfader]
    static let fixed: [String] = ["PLAY", "REC", "PATTERNS", "ARRANGE", "EQ", "ROLL", "UNDO", "REDO", "METRONOME", "CHORD", "OCTAVE ▲",
                                  "OCTAVE ▼", "LFO1", "LFO2", "LFO3", "ENV", "FX", "MOD", "MORPH", "MIX", "MST",
                                  "ARM MST", "GRID ▲", "GRID ▼", "SHIFT", "ARP", "SOUND ◀", "SOUND ▶", "PAGE ◀", "PAGE ▶", "PAGE ▲",
                                  "PAGE ▼", bpm, level, xfader]

    /// Все имена (список действий нажатия ручки в окне MIDI MAP): постоянные, затем с номерами.
    static var all: [String] {
        var out: [String] = fixed.filter { !continuous.contains($0) }
        for n in 1...Params.maxTracks { out.append("T\(n)") }
        for p in ["MUTE", "SOLO", "ARM"] {
            for n in 1...Params.maxTracks { out.append("\(p) \(n)") }
        }
        for n in 1...16 { out.append("STEP \(n)") }
        for n in 1...25 { out.append("KEY \(n)") }
        for n in 1...Scales.chordKinds.count { out.append("CHORD TYPE \(n)") }
        for n in 1...8 { out.append("ROW \(n)") }
        for n in 1...PagesColumn.rows { out.append("PAGE \(n)") }
        return out
    }

    static func clip(_ track: Int, _ row: Int) -> String {
        return "CLIP \(track + 1).\(row + 1)"
    }

    /// Номер в конце имени («MUTE 3» → 3); nil — другое имя.
    static func number(_ name: String, prefix: String) -> Int? {
        guard name.hasPrefix(prefix) else { return nil }
        return Int(name.dropFirst(prefix.count))
    }

    /// Ячейка «CLIP t.r» → (дорожка, строка окна), с нуля.
    static func cell(_ name: String) -> (Int, Int)? {
        guard name.hasPrefix("CLIP ") else { return nil }
        let parts = name.dropFirst(5).split(separator: ".")
        guard parts.count == 2, let t = Int(parts[0]), let r = Int(parts[1]) else { return nil }
        return (t - 1, r - 1)
    }
}

/// Кнопки по MIDI: нажатие и отпускание — те же действия, что у пальца.
extension AppModel {
    func midiButtonPress(_ name: String) {
        ensureAudio()
        if midiPressFixed(name) { return }
        if let (t, r) = MidiButtons.cell(name) {
            let rows: [Int?] = gridWindow.rows
            guard project.tracks.indices.contains(t), rows.indices.contains(r), let k = rows[r] else { return }
            let trackID = project.tracks[t].id
            let hold = DispatchWorkItem { [weak self] in
                guard let self, self.midiRun.cellDown.removeValue(forKey: name) != nil,
                      let i = self.project.tracks.firstIndex(where: { $0.id == trackID }) else { return }
                self.select(track: i)
                self.setEditSlot(i, k)
            }
            midiRun.cellDown[name] = (trackID, k, hold)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: hold)
            return
        }
        if let n = MidiButtons.number(name, prefix: "ROW ") {
            let rows: [Int?] = gridWindow.rows
            guard n >= 1 && n <= rows.count, let k = rows[n - 1] else { return }
            queueScene(k)
            return
        }
        if let n = MidiButtons.number(name, prefix: "PAGE "), n >= 1 && n <= PagesColumn.rows {
            midiPagePress(n - 1)
            return
        }
        if let n = MidiButtons.number(name, prefix: "T"), n >= 1 && n <= project.tracks.count {
            select(track: n - 1)
            return
        }
        if midiPressTrackButton(name) { return }
        if let n = MidiButtons.number(name, prefix: "KEY "), let notes = keyNotes(n - 1) {
            keyDown(id: midiKeyId(name), notes: notes, velocity: 1)
            return
        }
        if let n = MidiButtons.number(name, prefix: "CHORD TYPE "), n >= 1 && n <= Scales.chordKinds.count {
            chooseChordType(n - 1)
            return
        }
        if let n = MidiButtons.number(name, prefix: "STEP "), n >= 1 && n <= 16 {
            let index: Int = viewPages.lowerBound * 16 + n - 1
            guard seq.pages.indices.contains(index / 16), index < seq.length else { return }
            heldSteps.insert(index)
            if n == 1 { midiRun.lengthBlockedContext = nil }
            midiRun.stepDown[name] = (index, Date.timeIntervalSinceReferenceDate, padPage)
            beginGesture()
        }
    }

    func midiButtonRelease(_ name: String, cancelled: Bool = false) {
        if let cell = midiRun.cellDown.removeValue(forKey: name) {
            cell.hold.cancel()
            if !cancelled, let i = project.tracks.firstIndex(where: { $0.id == cell.trackID }) {
                tapCell(i, cell.slot)
            }
        }
        switch name {
        case "LFO1": setSource(1, held: false)
        case "LFO2": setSource(2, held: false)
        case "LFO3": setSource(3, held: false)
        case "ENV": setSource(4, held: false)
        case "FX": pageRelease(.fx)
        case "MOD": pageRelease(.mod)
        case "MORPH": morphRelease(cancelled: cancelled)
        case "SHIFT": shiftReleased()
        default: break
        }
        if name.hasPrefix("KEY ") { keyUp(id: midiKeyId(name)) }
        if let n = MidiButtons.number(name, prefix: "PAGE ") { midiRun.pagesDown.removeAll { $0 == n - 1 } }
        if let step = midiRun.stepDown.removeValue(forKey: name) {
            let index = step.index
            let quick = Date.timeIntervalSinceReferenceDate - step.at < 0.35
            if cancelled && index % 16 == 0 && usedSteps.contains(index) {
                midiRun.lengthBlockedContext = midiRun.padContext
            }
            if !cancelled && quick && step.page == padPage && heldSteps.contains(index) && !usedSteps.contains(index) {
                toggleStep(index)
            }
            heldSteps.remove(index)
            usedSteps.remove(index)
            endGesture()
        }
    }

    /// Постоянные кнопки (верхняя панель, клавиатура, колонки, MIX, MST): true — нажатие обработано.
    private func midiPressFixed(_ name: String) -> Bool {
        let sources: [String] = ["LFO1", "LFO2", "LFO3", "ENV"]
        if let i = sources.firstIndex(of: name) {
            if channel != .master { setSource(i + 1, held: true) }
            return true
        }
        switch name {
        case "PLAY": togglePlay()
        case "REC": toggleRec()
        case "PATTERNS": togglePatterns()
        case "ARRANGE": toggleArrange()
        case "EQ": toggleEqView()
        case "ROLL": toggleRoll()
        case "UNDO": undoTapped()
        case "REDO": redo()
        case "METRONOME": toggleMetronome()
        case "CHORD": chordTap()
        case "OCTAVE ▲": setOctave(octave + 1)
        case "OCTAVE ▼": setOctave(octave - 1)
        case "FX": pagePress(.fx)
        case "MOD": pagePress(.mod)
        case "MORPH": morphPress()
        case "MIX": select(channel: .mix)
        case "MST": select(channel: .master)
        case "ARM MST": stemTap(StemRing.master)
        case "GRID ▲": gridArrow(-1)
        case "GRID ▼": gridArrow(1)
        case "SHIFT": if !shiftHeld { shiftPressed() }
        case "ARP": if channel == .track { setChordArpMode(!track.arp.mode) }
        case "SOUND ◀": folderArrow(-1)
        case "SOUND ▶": folderArrow(1)
        case "PAGE ◀": pageArrow(.left)
        case "PAGE ▶": pageArrow(.right)
        case "PAGE ▲": pageArrow(.up)
        case "PAGE ▼": pageArrow(.down)
        default: return false
        }
        return true
    }

    /// PAGE n (миниатюры страниц, 16.11): одна кнопка — эта страница играет и открыта; зажаты несколько — играют
    /// страницы от первой до последней зажатой (две соседние — две, первая и четвёртая — все четыре).
    private func midiPagePress(_ r: Int) {
        let n: Int = seq.pages.count
        guard r < n else { return }
        if !midiRun.pagesDown.contains(r) { midiRun.pagesDown.append(r) }
        let held: [Int] = midiRun.pagesDown.filter { $0 < n }
        let lo: Int = held.min() ?? r
        let hi: Int = held.max() ?? r
        playPages(lo, hi)
    }

    /// MUTE n, SOLO n, ARM n (кнопки M, S, ● в MIX; работают и вне MIX).
    private func midiPressTrackButton(_ name: String) -> Bool {
        let tracks: Int = project.tracks.count
        if let n = MidiButtons.number(name, prefix: "MUTE "), n >= 1 && n <= tracks {
            toggleMute(n - 1)
            return true
        }
        if let n = MidiButtons.number(name, prefix: "SOLO "), n >= 1 && n <= tracks {
            toggleSolo(n - 1)
            return true
        }
        if let n = MidiButtons.number(name, prefix: "ARM "), n >= 1 && n <= tracks {
            stemTap(n - 1)
            return true
        }
        return false
    }

    /// Касание клавиши для KEY n (не пересекается с нотами MIDI и пальцами).
    private func midiKeyId(_ name: String) -> Int {
        let k: Int = MidiButtons.number(name, prefix: "KEY ") ?? 0
        return Int.min + 10_000 + k
    }
}
