import Core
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
    static let sources = ["LFO1", "LFO2", "LFO3", "ENV"]
    static let mixModes = ["MIX LEVEL", "MIX PAN", "MIX MASK", "MIX FREQ"]
    static let masterModules = ["MST SAT", "MST COMP", "MST CLIP", "MST LIM"]
    static let mixOrder = [MixMode.level, MixMode.pan, MixMode.mask, MixMode.freq]
    static let masterOrder = [MasterScope.comp, MasterScope.clip, MasterScope.sat, MasterScope.lim]

    static func channel(_ name: String) -> Channel? {
        switch name {
        case "MIX": return .mix
        case "MST": return .master
        default: return nil
        }
    }

    static func fxModPage(_ name: String) -> GridPage? {
        switch name {
        case "FX": return .fx
        case "MOD": return .mod
        default: return nil
        }
    }

    static let fixed: [String] = ["PLAY", "REC", "PATTERNS", "ARRANGE", "EQ", "ROLL", "UNDO", "REDO", "METRONOME", "CHORD", "OCTAVE ▲",
                                  "OCTAVE ▼", "FX", "MOD", "MORPH", "MIX", "MST",
                                  "ARM MST", "GRID ▲", "GRID ▼", "SHIFT", "ARP", "SOUND ◀", "SOUND ▶", "PAGE ◀", "PAGE ▶", "PAGE ▲",
                                  "PAGE ▼", bpm, level, xfader] + sources + mixModes + masterModules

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
        midiStepPress(name, key: .virtual(name))
    }

    func midiButtonRelease(_ name: String, cancelled: Bool = false) {
        if let cell = midiRun.cellDown.removeValue(forKey: name) {
            cell.hold.cancel()
            if !cancelled, let i = project.tracks.firstIndex(where: { $0.id == cell.trackID }) {
                tapCell(i, cell.slot)
            }
        }
        if let target = MidiButtons.channel(name) {
            midiChannelRelease(target, cancelled: cancelled)
        }
        if let i = MidiButtons.sources.firstIndex(of: name), heldSources.contains(i + 1) {
            setSource(i + 1, held: false)
        }
        switch name {
        case "CHORD":
            if let pending = midiRun.chordHold {
                pending.cancel()
                midiRun.chordHold = nil
                if !cancelled { chordTap() }
            }
        case "FX": pageRelease(.fx)
        case "MOD": pageRelease(.mod)
        case "MORPH": morphRelease(cancelled: cancelled)
        case "SHIFT": shiftReleased()
        case "OCTAVE ▲": octaveRelease(0, cancelled: cancelled)
        case "OCTAVE ▼": octaveRelease(1, cancelled: cancelled)
        default: break
        }
        if name.hasPrefix("KEY ") { keyUp(id: midiKeyId(name)) }
        if let n = MidiButtons.number(name, prefix: "PAGE ") { midiPageRelease(n - 1, cancelled: cancelled) }
        midiStepRelease(.virtual(name), cancelled: cancelled)
    }

    func midiStepPress(_ name: String, key: MidiStepKey) {
        guard let n = MidiButtons.number(name, prefix: "STEP "), (1...16).contains(n) else { return }
        let page = padPage
        let index = page.page * Params.stepsPerPage + n - 1
        guard index < seq.length, seq.step(index) != nil else { return }
        let at = Date.timeIntervalSinceReferenceDate
        let press = MidiStepPress(index: index, at: at, page: page)

        if let endpoint = key.endpoint, n == 1 {
            midiRun.lengthCopies[endpoint] = nil
            midiRun.lengthBlocked.remove(endpoint)
        }
        if midiRun.stepDown.isEmpty { beginGesture() }
        midiRun.stepDown[key] = press
        heldSteps.insert(index)
        // Продлить ноту сразу по нажатию цели. Порядок отпускания пэдов не должен менять результат.
        if channel == .track, seq.step(index)?.on == false,
           let source = midiRun.stepDown.filter({
               $0.value.page == page && $0.value.index < index && $0.value.at < at &&
                   heldSteps.contains($0.value.index) && seq.step($0.value.index)?.on == true
           }).min(by: { $0.value.at < $1.value.at }) {
            let origin = source.value.index
            let old = seq.step(origin)
            midiRun.stepDown[source.key]?.consumed = true
            midiRun.stepDown[key]?.consumed = true
            setNoteLength(origin, index - origin + 1)
            if let old, let endpoint = key.endpoint, endpoint == source.key.endpoint,
               origin % Params.stepsPerPage == 0, let result = seq.step(origin) {
                midiRun.lengthCopies[endpoint] = MidiStepCopy(index: origin, tapIndex: index, page: page,
                                                              old: old, copied: result)
            }
        }
    }

    func midiStepRelease(_ key: MidiStepKey, cancelled: Bool, lengthGesture: Bool = false) {
        guard let step = midiRun.stepDown.removeValue(forKey: key) else { return }
        let index = step.index
        let used = usedSteps.contains(index)
        let current = step.page == padPage && heldSteps.contains(index)
        if let endpoint = key.endpoint, index % Params.stepsPerPage == 0 {
            if lengthGesture && current {
                if used { midiRun.lengthBlocked.insert(endpoint) }
            } else {
                midiRun.lengthCopies[endpoint] = nil
            }
        }
        let quick = Date.timeIntervalSinceReferenceDate - step.at < 0.35
        if !cancelled && current && quick && !step.consumed && !used {
            if let source = midiRun.stepDown.filter({
                $0.value.page == step.page && $0.value.index != index && $0.value.at < step.at &&
                    heldSteps.contains($0.value.index)
            }).min(by: { $0.value.at < $1.value.at }) {
                midiRun.stepDown[source.key]?.consumed = true
                let origin = source.value.index
                if let old = copyStep(from: origin, to: index), let endpoint = key.endpoint,
                   endpoint == source.key.endpoint, origin % Params.stepsPerPage == 0, let result = seq.step(index) {
                    midiRun.lengthCopies[endpoint] = MidiStepCopy(index: index, tapIndex: index, page: step.page,
                                                                 old: old, copied: result)
                }
            } else {
                toggleStep(index)
            }
        }
        if !midiRun.stepDown.values.contains(where: { $0.index == index && $0.page == step.page }) {
            heldSteps.remove(index)
            usedSteps.remove(index)
        }
        if midiRun.stepDown.isEmpty { endGesture() }
    }

    func midiPatternLength(_ n: Int, source: Int32) {
        let copy = midiRun.lengthCopies.removeValue(forKey: source)
        guard !midiRun.lengthBlocked.contains(source) else { return }
        let index = padPage.page * Params.stepsPerPage + n - 1
        beginGesture()
        if let copy, copy.page == padPage, copy.tapIndex == index, seq.step(copy.index) == copy.copied {
            restoreStep(copy.index, copy.old)
        }
        setPatternLength(lastIndex: index)
        endGesture()
    }

    /// Постоянные кнопки (верхняя панель, клавиатура, колонки, MIX, MST): true — нажатие обработано.
    private func midiPressFixed(_ name: String) -> Bool {
        if let target = MidiButtons.channel(name) {
            midiChannelPress(target)
            return true
        }
        if let i = MidiButtons.sources.firstIndex(of: name) {
            switch channel {
            case .track: setSource(i + 1, held: true)
            case .mix: mixMode = MidiButtons.mixOrder[i]
            case .master: pressMasterModule(MidiButtons.masterOrder[i])
            }
            return true
        }
        if let i = MidiButtons.mixModes.firstIndex(of: name) {
            if channel == .mix { mixMode = MidiButtons.mixOrder[i] }
            return true
        }
        if let module = MidiButtons.masterModules.firstIndex(of: name) {
            if channel == .master { pressMasterModule(module) }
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
        case "CHORD":
            let pending = DispatchWorkItem { [weak self] in
                guard let self, self.midiRun.chordHold != nil else { return }
                self.midiRun.chordHold = nil
                self.chordMenuOpen = true
            }
            midiRun.chordHold = pending
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: pending)
        case "OCTAVE ▲": octavePress(0)
        case "OCTAVE ▼": octavePress(1)
        case "FX": pagePress(.fx)
        case "MOD": pagePress(.mod)
        case "MORPH": morphPress()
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

    /// Удержание открывает страницу или диапазон для правки. Свободная кнопка принимает тап и двойной тап.
    private func midiPagePress(_ row: Int) {
        let press = MidiPagePress(context: PagePreviewContext(padPage), at: ProcessInfo.processInfo.systemUptime)
        midiRun.pagesDown[row] = press
        guard seq.pages.indices.contains(row) else { return }
        Later.run(PagePreviewContext.holdTime) { [weak self] in
            guard let self, self.midiRun.pagesDown[row]?.at == press.at,
                  self.midiRun.pagesDown[row]?.held == false else { return }
            self.holdMidiPreview(row, context: press.context)
        }
    }

    private func holdMidiPreview(_ row: Int, context: PagePreviewContext) {
        guard context == PagePreviewContext(padPage), seq.pages.indices.contains(row) else { return }
        midiRun.pagesDown[row]?.held = true
        let rows = heldMidiPreview(context)
        let range = (rows.min() ?? row)...(rows.max() ?? row)
        editPreviewPage(range.lowerBound, context: context)
        if range.count > 1 { midiPreviewRange = MidiPreviewRange(context: context, range: range) }
    }

    private func heldMidiPreview(_ context: PagePreviewContext) -> [Int] {
        midiRun.pagesDown.compactMap { row, press in
            press.context == context && press.held && seq.pages.indices.contains(row) ? row : nil
        }
    }

    private func midiPageRelease(_ row: Int, cancelled: Bool) {
        guard let press = midiRun.pagesDown.removeValue(forKey: row), !cancelled, !press.held,
              press.context == PagePreviewContext(padPage) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let count = seq.pages.count
        if row >= count {
            guard now - press.at < PagePreviewContext.holdTime else { return }
            midiEmptyPageTap(row, context: press.context, count: count, at: now)
            return
        }
        if now - press.at >= PagePreviewContext.holdTime {
            editPreviewPage(row, context: press.context)
            return
        }
        if !heldMidiPreview(press.context).isEmpty { return }
        let peers = midiRun.pagesDown.filter { other, peer in
            other < count && peer.context == press.context && !peer.held && now - peer.at < PagePreviewContext.holdTime
        }
        for other in peers.keys { midiRun.pagesDown[other]?.held = true }
        playPreviewPages(min(row, peers.keys.min() ?? row), max(row, peers.keys.max() ?? row), context: press.context)
    }

    private func midiEmptyPageTap(_ row: Int, context: PagePreviewContext, count: Int, at: Double) {
        guard count < Params.maxPages else { return }
        let rows = midiRun.pagesDown.keys.filter { other in
            other < count && midiRun.pagesDown[other]?.context == context
        }
        for other in rows { midiRun.pagesDown[other]?.held = true }
        let selection = rows.min().flatMap { lower in
            rows.max().map { MidiPreviewRange(context: context, range: lower...$0) }
        }
        if let previous = midiRun.pageTap, previous.row == row, previous.context == context,
           previous.count == count, at - previous.at < 0.3 {
            midiRun.pageTap = nil
            guard let range = previous.selection?.range, range.upperBound < count,
                  count + range.count <= Params.maxPages else { return }
            editSeq { t in
                let copy = Array(t.pages[range])
                if t.endsShortOnLastPage {
                    t.appendSteps(copy.flatMap { $0 })
                } else {
                    t.changePages { $0.append(contentsOf: copy) }
                }
            }
            viewPage = count
            spanView = false
            return
        }
        midiRun.pageTap = MidiPageTap(row: row, selection: selection, context: context, count: count, at: at)
        Later.run(0.3) { [weak self] in
            guard let self, self.midiRun.pageTap?.at == at else { return }
            self.midiRun.pageTap = nil
            if context == PagePreviewContext(self.padPage) && self.seq.pages.count == count {
                self.addPage()
                self.spanView = false
            }
        }
    }

    /// MUTE n, SOLO n, ARM n (кнопки M, S, ● в MIX; работают и вне MIX).
    private func midiPressTrackButton(_ name: String) -> Bool {
        let tracks: Int = project.tracks.count
        if let n = MidiButtons.number(name, prefix: "MUTE "), n >= 1 && n <= tracks {
            if midiMixHeld {
                useMidiSolo()
                toggleSolo(n - 1)
            } else {
                toggleMute(n - 1)
            }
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
