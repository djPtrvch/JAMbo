import Core
import JAMboAudio
import AVFoundation
import AVKit
import SwiftUI
#if DEBUG
import UniformTypeIdentifiers
#endif

/// SETTINGS (S9d): стрелка назад и «Settings»; подпись SECTIONS и вкладки (APPEARANCE — тоже
/// вкладка); ниже — с чертой — открытая вкладка. Всё прокручивается пальцем.
struct SettingsPage: View {
    let model: AppModel
    let back: () -> Void

    var body: some View {
        verticalStack(alignment: .leading, spacing: 8) {
            MenuBackHeader(title: "SETTINGS", back: back)
            MenuScroll {
                verticalStack(alignment: .leading, spacing: 8) {
                    FieldLabel(title: "SECTIONS")
                    tabs
                    Divider().overlay(theme.line).padding(.vertical, 6)
                    section
                }
                .padding(.trailing, 6)
            }
        }
        .flexibleFrame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Вкладки по 3 в ряд — обычные строки, не LazyVGrid: ленивая сетка в ScrollView после прокрутки вниз и обратно
    /// (вкладка OUTPUT) не прорисовывала верхние ряды (9.11).
    private var tabs: some View {
        let all: [SettingsTab] = SettingsTab.allCases
        let rows: [Int] = Array(stride(from: 0, to: all.count, by: 3))
        return verticalStack(spacing: 4) {
            ForEach(rows, id: \.self) { r in
                horizontalStack(spacing: 4) {
                    ForEach(all[r..<min(r + 3, all.count)], id: \.self) { t in
                        MenuItem(title: t.rawValue, current: model.settingsTab == t) { model.settingsTab = t }
                    }
                }
            }
        }
    }

    /// Открытая вкладка — AnyView (S14: 11 веток switch давали глубоко вложенный тип и много кода у компилятора).
    private var section: AnyView {
        switch model.settingsTab {
        case .engine: return AnyView(EngineSettings(model: model))
        case .record: return AnyView(RecordSettingsView.view(model))
        case .sampler: return AnyView(SamplerSettings.view(model))
        case .sidechain: return AnyView(SidechainSettings.view(model))
        case .output: return AnyView(OutputSettings.view(model))
        case .appearance: return AnyView(AppearanceSettings.view(model))
        case .mix: return AnyView(MixSettings.view(model))
        case .morph: return AnyView(MorphSettings.view(model))
        case .random: return AnyView(RandomSettings(model: model))
        case .level: return AnyView(LevelSettings.view(model))
        case .defaults: return AnyView(DefaultsSettings.view(model))
        case .arrange: return AnyView(ArrangeSettings.view(model))
        }
    }
}

/// ARRANGE (S15): TRACKS — FIX (по умолчанию: кнопки EXPANDED / COMPACT под измерителем) или SCALE (масштаб строк
/// двумя пальцами по вертикали); FOLLOW PLAYHEAD; ROW REPEATS — клипы строки
/// в аранжировку на длину × повторы строки. Шаг сетки — в меню кнопки сетки аранжировщика.
enum ArrangeSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        let scale: Bool = m.settings.arrangeScale
        return FormRows(rows: [
            .label("TRACKS"),
            .choices([MenuChoice(title: "FIX", current: !scale) { m.setArrScale(false) },
                      MenuChoice(title: "SCALE", current: scale) { m.setArrScale(true) }]),
            .note("FIX: track height by the buttons under the level meter — EXPANDED (8 tracks fill the window, more tracks scroll) or COMPACT (all tracks fit the window). SCALE: pinch vertically with two fingers to resize the tracks."),
            .toggle("FOLLOW PLAYHEAD", m.settings.arrangeFollow) { v in m.updateSettings { $0.arrangeFollow = v } },
            .note("ON: while playing, the arranger scrolls to keep the playhead in view."),
            .toggle("ROW REPEATS", m.settings.arrangeRepeats) { v in m.updateSettings { $0.arrangeRepeats = v } },
            .note("ON: clips go to the arrangement as long as the row repeats (×4 on a 1-bar clip — a 4-bar block). OFF: one pass."),
        ])
    }
}

/// AUDIO ENGINE: фактическая частота, буфер и задержка (строка «Now:», раз в 0,5 с); BACKGROUND AUDIO.
struct EngineSettings: View {
    let model: AppModel

    var body: some View {
        let m: AppModel = model
        let now: AnyView = AnyView(TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            SettingsNote(text: "Now: \(m.audio.statusLine)")
        })
        var rows: [FormRow] = [
            .view(now),
            .note("Always 48 kHz with a 256-sample buffer; iPadOS may choose another buffer."),
            .toggle("BACKGROUND AUDIO", m.settings.backgroundAudio) { m.setBackgroundAudio($0) },
            .note("ON: the sound keeps playing when JAMbo is in the background or the screen is locked. OFF: the sound stops."),
            .toggle("MULTICORE", m.settings.multicore) { m.setMulticore($0) },
            .view(poolLine),
            .note("ON: synth tracks are shared between several CPU cores — more tracks and voices before the sound breaks up. OFF: one core."),
        ]
        #if DEBUG
        rows.append(.view(AnyView(ExportDiagnosticsButton())))
        #endif
        return FormRows(rows: rows)
    }
}

#if DEBUG
private struct ExportDiagnosticsButton: View {
    @State private var document: DiagnosticsDocument?
    @State private var exporting = false
    @State private var showError = false
    @State private var errorMessage = ""

    var body: some View {
        MenuItem(title: "Export Diagnostics") {
            do {
                document = DiagnosticsDocument(data: try LifecycleTrace.exportJournal())
                exporting = true
            } catch {
                report(error)
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                      defaultFilename: "JAMbo-Diagnostics") { result in
            if case .failure(let error) = result { report(error) }
        }
        .alert("Export failed", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }

    private func report(_ error: Error) {
        errorMessage = error.localizedDescription
        showError = true
    }
}

private struct DiagnosticsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

extension EngineSettings {
    /// Состояние MULTICORE (раз в 0,5 с).
    var poolLine: AnyView {
        let m: AppModel = model
        return AnyView(TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            SettingsNote(text: "Now: " + m.audio.poolStatus + "\n" + m.audio.loadLine)
        }
        .onAppear { m.audio.core.profile.enabled = true }
        .onDisappear { m.audio.core.profile.enabled = false })
    }
}

/// Громкость метронома (как SWING в меню клавиатуры): полоса, тап и протягивание (0…200 %, 100 % — прежний уровень).
struct MetronomeSlider: View {
    let model: AppModel

    var body: some View {
        let v: Double = model.settings.metronomeVol
        let n: Double = v / 200
        return verticalStack(alignment: .leading, spacing: 6) {
            horizontalStack {
                Text("METRONOME").font(.system(size: 13, weight: .bold)).foregroundStyle(theme.text)
                Spacer()
                Text("\(Int(v))%").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(theme.text)
            }
            GeometryReader { g in
                menuSliderBar(g.size.width, n)
                    .rectangularHitArea()
                    .gesture(drag(g.size.width))
            }
            .fixedFrame(height: 24)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    private func drag(_ w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                let k: Double = Double(min(max(0, g.location.x / max(1, w)), 1))
                model.setMetronomeVol(k * 200)
            }
    }
}

/// RECORD: QUANTIZE, ARRANGE REC START, DRUM STEP PAINT (17.11: палец по шагам на ударной — триги; иначе длинная нота), METRONOME (STEP SWIPE для всех дорожек убран 7.11; OVERDUB — в меню клавиатуры; AUTOMATION RECORDING — с автоматизацией).
enum RecordSettingsView {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        return FormRows(rows: [
            .toggle("QUANTIZE", m.settings.record.quantize) { m.setQuantize($0) },
            .note("ON: a note played with REC lands on the nearest step. OFF: on the step where it was played."),
            .label("ARRANGE REC START"),
            .choices([MenuChoice(title: "PLAYHEAD", current: !m.settings.record.arrFromStart) { m.updateSettings { $0.record.arrFromStart = false } },
                      MenuChoice(title: "BEGINNING", current: m.settings.record.arrFromStart) { m.updateSettings { $0.record.arrFromStart = true } }]),
            .note("Live recording into the arrangement (hold ARRANGE + tap REC, then PLAY in the pattern grid): PLAYHEAD — from the playhead. BEGINNING — always from the start of the timeline."),
            .toggle("DRUM STEP PAINT", m.settings.drumPaint) { v in m.updateSettings { $0.drumPaint = v } },
            .note("Drum and sample tracks: sliding a finger along the steps puts a trig on every step you pass. OFF — one long note, as on synth tracks."),
            .view(AnyView(MetronomeSlider(model: m))),
            .note("Click volume: 100% — the usual level, up to 200%."),
        ])
    }
}

/// SAMPLER: STRETCH — алгоритм таймстретча RATE (NORMAL по умолчанию, BEAT); SLICE NOTES — ноты маркеров нарезки по
/// хроматической клавиатуре или по гамме; PITCH SHIFT и START / END SHIFT (9.11) — TAP или HOLD; CLEAR SAMPLE LOCKS (S11b).
enum SamplerSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        let st: AppSettings = m.settings
        return FormRows(rows: [
            .label("STRETCH"),
            .choices([MenuChoice(title: "NORMAL", current: !st.stretchBeat) { m.setStretchBeat(false) },
                      MenuChoice(title: "BEAT", current: st.stretchBeat) { m.setStretchBeat(true) }]),
            .note("Rate knob in Stretch mode keeps the pitch while the speed changes. NORMAL — for any material: tones stay clean, hits stay sharp. BEAT — lighter, for drum loops."),
            .label("SLICE NOTES"),
            .choices([MenuChoice(title: "CHROMATIC", current: st.sliceMap == .chromatic) { m.setSliceMap(.chromatic) },
                      MenuChoice(title: "SCALE", current: st.sliceMap == .scale) { m.setSliceMap(.scale) }]),
            .note("Markers in the sample editor play their slice from a piano key. CHROMATIC: markers go up by semitone from C3 (C3, C#3, D3…). SCALE: markers follow the notes of the selected scale from its root note in octave 3; the marker notes change with the scale."),
            .label("PITCH SHIFT"),
            .choices([MenuChoice(title: "TAP", current: st.pitchShiftTap) { m.updateSettings { $0.pitchShiftTap = true } },
                      MenuChoice(title: "HOLD", current: !st.pitchShiftTap) { m.updateSettings { $0.pitchShiftTap = false } }]),
            .note("How the sample Pitch knob (and its step locks) goes to whole semitones. TAP: SHIFT + tap on Pitch switches the track's knob to semitones (Pitch Semi) and back. HOLD: turn with SHIFT held — semitones, without SHIFT — smooth. LFO and ENV stay smooth."),
            .label("START / END SHIFT"),
            .choices([MenuChoice(title: "TAP", current: st.startEndShiftTap) { m.updateSettings { $0.startEndShiftTap = true } },
                      MenuChoice(title: "HOLD", current: !st.startEndShiftTap) { m.updateSettings { $0.startEndShiftTap = false } }]),
            .note("How Start and End go in steps of the sample length (0, 1/8, 1/4, 1/2, 3/4, the end). TAP: SHIFT + tap on Start or End switches that knob of the track to steps (Start Step, End Step) and back. HOLD: turn with SHIFT held — steps, without SHIFT — smooth."),
            .toggle("CLEAR SAMPLE LOCKS", st.clearSampleLocks) { m.setClearSampleLocks($0) },
            .note("ON: loading sounds from the library onto a track removes its sample locks — those steps play the track sound at their own note. Preset locks stay. OFF: sample locks keep their samples."),
            .toggle("WARP TO PROJECT BPM", st.warpProjectBpm) { on in m.setWarpProjectBpm(on) },
            .note("ON: opening WARP for a sample without its own file BPM sets the file BPM to the project tempo."),
        ])
    }
}

/// SIDECHAIN: приглушаются ли посылы Reverb, Delay, Drive тем же Sidechain, что и выход дорожки. MUTE TAILS убран
/// (решение пользователя): хвосты эффектов заглушённой дорожки всегда доигрывают.
enum SidechainSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        return FormRows(rows: [
            .label("DUCK SENDS"),
            .toggle("REVERB", m.scSend(0)) { m.setScSend(0, $0) },
            .toggle("DELAY", m.scSend(1)) { m.setScSend(1, $0) },
            .toggle("DRIVE", m.scSend(2)) { m.setScSend(2, $0) },
            .note("ON: the send level of the effect is ducked by Duck too. Effect tails keep playing. OFF: the send is not ducked."),
        ])
    }
}

/// OUTPUT: системный выбор выхода (как в Пункте управления) и текущий выход.
enum OutputSettings {
    static func view(_ model: AppModel) -> some View {
        verticalStack(alignment: .leading, spacing: 8) {
            FieldLabel(title: "OUTPUT")
            horizontalStack(spacing: 8) {
                RoutePicker(tint: theme.text, active: theme.accent)
                    .fixedFrame(width: 48, height: 48)
                    .background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text(OutputSettings.current()).font(.system(size: 13, weight: .bold)).lineLimit(2)
                        .foregroundStyle(theme.text)
                }
            }
            SettingsNote(text: "Tap the AirPlay icon to choose where the sound goes: the iPad speakers, headphones, Bluetooth, AirPlay or a USB audio interface. The same choice is in Control Center.")
            MonitorSettingsRows.view(model)
        }
    }

    /// Имя текущего выхода (несколько — через запятую).
    static func current() -> String {
        let outs: [AVAudioSessionPortDescription] = AVAudioSession.sharedInstance().currentRoute.outputs
        if outs.isEmpty { return "No output" }
        return outs.map { $0.portName }.joined(separator: ", ")
    }
}

/// OUTPUT → MONITORING (Headphone Monitor): пути референса (через модули мастера, через монитор-цепочку), подгонка
/// громкости референса к миксу и ручная подстройка ±12 dB (шаг 0,5 dB). Хранится в настройках монитора (UserDefaults).
enum MonitorSettingsRows {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        let s: MonitorSettings = m.monitor
        return FormRows(rows: [
            .head("MONITORING"),
            .toggle("REF THROUGH MASTER CHAIN", s.refMaster) { v in m.setMonitor { $0.refMaster = v } },
            .note("The reference track goes through the master modules and the master EQ, like the mix."),
            .toggle("REF THROUGH HEADPHONE MONITOR", s.refMonitor) { v in m.setMonitor { $0.refMonitor = v } },
            .note("If off, the A/B comparison is unfair: the mix is heard with the correction, the reference without (RAW on the A/B switch)."),
            .toggle("REF LOUDNESS MATCH", s.refMatch) { v in m.setMonitor { $0.refMatch = v } },
            .note("The reference is matched to the mix: short-term loudness of the mix against the integrated loudness of the reference."),
            .label("REF TRIM " + (s.refTrim == 0 ? "0.0 dB" : String(format: "%+.1f dB", s.refTrim))),
            .choices([
                MenuChoice(title: "−0.5 dB", current: false) { m.setMonitor { $0.refTrim = Swift.max(-12, $0.refTrim - 0.5) } },
                MenuChoice(title: "0", current: s.refTrim == 0) { m.setMonitor { $0.refTrim = 0 } },
                MenuChoice(title: "+0.5 dB", current: false) { m.setMonitor { $0.refTrim = Swift.min(12, $0.refTrim + 0.5) } },
            ]),
            .note("The spaces of SPACE are rendered from measurements of real rooms: Studio CR7 and Hall from the spatial room impulse responses of WDR Control Room 7 and the WDR Small Broadcast Studio (A Spatial Audio Impulse Response Compilation Captured at the WDR Broadcast Studios, P. Stade, B. Bernschütz, M. Rühl, TH Köln; CC BY 4.0). Heads: FABIAN head-related transfer function data base (F. Brinkmann et al., TU Berlin; CC BY 4.0); SADIE H15 and SADIE H3 from the SADIE II database (University of York; Apache License 2.0)."),
        ])
    }
}

/// APPEARANCE: тема SYSTEM (как на iPad), LIGHT, DARK; MASTER FX DISPLAY SCALE — масштаб дисплеев окон модулей
/// мастера (48, 32, 16 dB); KNOB GROUPS IN COLUMNS — группы ручек столбцами (16.11);
/// FX ANIMATION — картинки FX в окне сэмпла.
enum AppearanceSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        let themes: [MenuChoice] = Appearance.allCases.map { (a: Appearance) -> MenuChoice in
            MenuChoice(title: a.rawValue, current: m.appearance == a) { m.setAppearance(a) }
        }
        let scales: [MenuChoice] = AppSettings.displayScales.map { (d: Int) -> MenuChoice in
            MenuChoice(title: "\(d) dB", current: m.settings.displayScale == d) { m.updateSettings { $0.displayScale = d } }
        }
        return FormRows(rows: [
            .label("THEME"),
            .choices(themes),
            .note("SYSTEM follows the iPad setting."),
            .label("MASTER FX DISPLAY SCALE"),
            .choices(scales),
            .note("Zoom of the level displays in the master effect windows (COMP, CLIP, LIM): from 0 dBFS down to −48, −32 or −16 dB."),
            .toggle("KNOB GROUPS IN COLUMNS", m.settings.knobColumns) { v in m.updateSettings { $0.knobColumns = v } },
            .note("OFF: each row of the 4×4 knob grid is one group (sound, envelope and filter, sends, mix). ON: each column is one group, as before. Locks, LFO assignments, automation and MIDI stay with their knobs."),
            .toggle("FX ANIMATION", m.settings.fxPictures) { m.setFxPictures($0) },
            .note("While an FX knob is turned, the sample window shows a picture of the effect."),
            .toggle("MIX BUTTON MOMENTARY", m.settings.mixHold) { v in m.updateSettings { $0.mixHold = v } },
            .toggle("MASTER BUTTON MOMENTARY", m.settings.masterHold) { v in m.updateSettings { $0.masterHold = v } },
            .note("Open the page while holding its button. Release to return."),
        ])
    }
}

/// MIX: переходы между проектами (действуют с переходами MIX, S10).
enum MixSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        return FormRows(rows: [
            .toggle("CHANGE KEY", m.settings.mixKey) { m.setMixKey($0) },
            .note("ON: on a MIX transition the scale and root note change to the new project. OFF: the scale and root note stay as they are."),
            .toggle("CROSSFADER", m.settings.mixCrossfader) { m.setMixCrossfader($0) },
            .note("ON: the crossfader between projects sets the tempo (only the tempo). OFF: no crossfader; the tempo follows the old pattern."),
        ])
    }
}

/// MORPH: MODE — TAP или HOLD (выбранная дорожка), SHIFT + MORPH — все дорожки; возврат после выключения режима.
enum MorphSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        let ret: [MenuChoice] = (0..<MorphReturn.names.count).map { (k: Int) -> MenuChoice in
            MenuChoice(title: MorphReturn.names[k], current: m.settings.morphReturn == k) { m.setMorphReturn(k) }
        }
        let hold: Bool = m.settings.morphHoldMode
        let rows: [FormRow] = [
            .label("MODE"),
            .choices([MenuChoice(title: "TAP", current: !hold) { m.updateSettings { $0.morphHoldMode = false } },
                      MenuChoice(title: "HOLD", current: hold) { m.updateSettings { $0.morphHoldMode = true } }]),
            .note(hold
                  ? "HOLD: while you hold MORPH, knobs change the selected track; let go — MORPH turns off and the knobs return."
                  : "TAP: tap MORPH to turn it on — knobs change the selected track; tap again to turn it off and return the knobs."),
            .note("Hold SHIFT + MORPH (in either mode): knobs change every track that has the parameter (each track moves by the same amount from its own value); let go — MORPH turns off."),
        ]
        return FormRows(rows: rows + [
            .label("RETURN"),
            .choices(ret),
            .note("How fast the knobs glide back when MORPH is turned off: OFF — at once, or over 1/4 bar to 2 bars at the current tempo."),
        ])
    }
}

/// RANDOM: SHIFT + CHORD — случайный ритм ударных и прогрессия; стиль и ритм сразу на все ударные дорожки.
struct RandomSettings: View {
    let model: AppModel

    var body: some View {
        let m: AppModel = model
        let s: AppSettings = m.settings
        return FormRows(rows: [
            .toggle("DRUMS", s.randomDrums) { m.setRandom(0, $0) },
            .note("SHIFT + tap on CHORD on a drum track (Kick, Snare, Hat, Clap, Perc, or a sample named kick, snare, hat, clap, perc, tom…) writes a random rhythm in the project's style (one style for all tracks). OFF: nothing."),
            .toggle("CHORDS / ARP", s.randomChords) { m.setRandom(1, $0) },
            .note("SHIFT + tap on CHORD on other tracks writes a random part in the project's style by the track's role: BASS (Sub, a sample named bass or 808, keyboard octave C2 and lower) — a bass line; KEYS (CHORD mode, a sample named chord, keys, piano) — chords in the style's rhythm; PAD (Texture, Granular, a sample named pad) — long chords; LEAD (other tracks) — a melody; ARP mode — an arpeggio. Bass and lead follow the last random progression. OFF: nothing."),
            .toggle("SAMPLES", s.randomSamples) { m.setRandom(4, $0) },
            .note("SHIFT + tap on RANDOM on a track with a sliced sample writes a random pattern of its slices in the project's style. Hold a slice flag in the sample editor to give the slice a role: KICK, SNARE (snare and clap), HAT, PERC play where the style puts these drums; BASS follows the style's bass rhythm, LEAD — its melody or chord rhythm; PAD plays rarely, never over itself. Without roles the slices are reshuffled like a break."),
            .toggle("SHOW PART TYPE", s.showPartType) { m.setRandom(5, $0) },
            .note("Holding CHORD on a melodic track opens the CHORD window with a PART column: BASS (bass, 808, sub), LEAD (lead, keys, piano) or PAD (pads, beds, textures, effects). The lit one is the random part SHIFT + CHORD will write; tap another to choose it for this track, tap the chosen one again to go back to automatic."),
            .toggle("STEPS ALL TRACKS", s.randomStepsAll) { m.setRandom(3, $0) },
            .note("SHIFT + tap on CHORD (or tap on RANDOM) writes parts on every track with a sound at once, each by its role — drums, slices, bass, keys, pad, lead, arpeggio — over one new progression in the project's style. The DRUMS, CHORDS / ARP and SAMPLES switches still apply."),
            .toggle("AUTO SWING", s.randomSwing) { m.setRandom(2, $0) },
            .note("A random rhythm also sets the track's Swing to suit the style."),
        ])
    }
}

/// LEVEL: регулятор громкости справа у дорожки — ABSOLUTE или RELATIVE.
enum LevelSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        let rel: Bool = m.settings.levelRelative
        return FormRows(rows: [
            .label("TRACK LEVEL FADER"),
            .choices([MenuChoice(title: "ABSOLUTE", current: !rel) { m.setLevelRelative(false) },
                      MenuChoice(title: "RELATIVE", current: rel) { m.setLevelRelative(true) }]),
            .note("ABSOLUTE: the fader on the right is the track volume in MIX. RELATIVE: the fader trims the track down from its MIX volume — it cannot go above the MIX volume (for example −10 dB), down to silence; when the MIX volume changes, the trimmed level moves with it. The trim is kept with the track and only works in RELATIVE."),
        ])
    }
}

/// DEFAULTS: свои значения ручек, модулей мастера и EQ по умолчанию (KnobDefaults) — как запомнить и сбросить; забыть все.
enum DefaultsSettings {
    static func view(_ model: AppModel) -> some View {
        let m: AppModel = model
        let n: Int = m.knobDefaultsCount
        return FormRows(rows: [
            .label("KNOB DEFAULTS"),
            .note("SHIFT + hold a knob: its value becomes the default (the knob shows SAVED). Double tap a knob: back to its default; double tap again: back to the factory value. Your defaults are used by NEW projects and ADD TRACK; saved projects stay as they are. Sound knobs keep their own defaults for the sampler and for each synth engine."),
            .note("SAVE DEFAULT in PRESETS of SAT, COMP, CLIP and LIM: all settings of the module become its default. SAVE DEFAULT in master EQ PRESETS: the bands become the master EQ of new projects."),
            .note(n == 0 ? "No saved defaults." : "Saved defaults: \(n)."),
            .choices([MenuChoice(title: "FORGET ALL", enabled: n > 0, red: true, current: false) { m.clearKnobDefaults() }]),
        ])
    }
}

/// Кнопка выбора выхода iOS (AVRoutePickerView).
struct RoutePicker: UIViewRepresentable {
    let tint: Color
    let active: Color

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        v.tintColor = UIColor(tint)
        v.activeTintColor = UIColor(active)
        return v
    }

    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        v.tintColor = UIColor(tint)
        v.activeTintColor = UIColor(active)
    }
}

/// Шапка вложенного меню: стрелка назад и название — один стиль во всех меню (docs/ai/ui-layout.md, «Общие правила оформления»):
/// 15 pt, жирный, заглавные, без разрядки; имя (проекта, дорожки) — как введено (caps: false).
struct MenuBackHeader: View {
    let title: String
    var caps: Bool = true
    let back: () -> Void

    var body: some View {
        horizontalStack(spacing: 4) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.text).fixedFrame(width: 40, height: 40).rectangularHitArea()
            }
            .buttonStyle(.plain)
            Text(caps ? title.uppercased() : title).font(.system(size: 15, weight: .bold))
                .lineLimit(1).foregroundStyle(theme.text)
        }
    }
}

/// Подпись поля над переключателями (9 px, --dim).
struct FieldLabel: View {
    let title: String

    var body: some View {
        Text(title).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(theme.text)
    }
}

/// Пояснение в меню (12 px, --dim).
struct SettingsNote: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(theme.dim).fixedSize(horizontal: false, vertical: true)
    }
}
