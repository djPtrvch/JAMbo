import Core
import JAMboAudio
import Foundation

/// Вкладки SETTINGS (S9d; частоты и размера буфера в настройках нет — всегда 48 кГц и 256; SCALE дисплеев
/// мастера — в APPEARANCE; APPEARANCE — вкладка; MIX, MORPH, LEVEL — решение
/// пользователя).
/// Порядок (3.11, решение пользователя) — по рядам из трёх: RECORD, SAMPLER, ARRANGE / MORPH, MIX, RANDOM /
/// LEVEL, DUCK, DEFAULTS / APPEARANCE, AUDIO ENGINE, OUTPUT.
enum SettingsTab: String, CaseIterable {
    case record = "RECORD"
    case sampler = "SAMPLER"
    case arrange = "ARRANGE"
    case morph = "MORPH"
    case mix = "MIX"
    case random = "RANDOM"
    case level = "LEVEL"
    case sidechain = "DUCK"
    case defaults = "DEFAULTS"
    case appearance = "APPEARANCE"
    case engine = "AUDIO ENGINE"
    case output = "OUTPUT"
}

/// Настройки приложения (общие для проектов, UserDefaults): применяются сразу.
extension AppModel {

    func channelHoldEnabled(_ channel: Channel) -> Bool {
        switch channel {
        case .mix: return settings.mixHold
        case .master: return settings.masterHold
        case .track: return false
        }
    }

    /// Экран и MIDI могут одновременно удерживать кнопку. При отпускании активной возвращается предыдущая.
    func channelHold(_ target: Channel, midi: Bool, down: Bool) {
        let index = channelHolds.firstIndex { $0.channel == target && $0.midi == midi }
        if down {
            guard index == nil, channelHoldEnabled(target) else { return }
            if channelHolds.isEmpty {
                channelBeforeHold = (channel == target ? .track : channel, PagePreviewContext(padPage),
                                     viewPage, spanView, midiPreviewRange)
            }
            channelHolds.append((target, midi))
            if !midi { _ = closeWindowOnChannelDoubleTap(target) }
            select(channel: target)
        } else if let index {
            let wasLast = index == channelHolds.count - 1
            channelHolds.remove(at: index)
            let origin = channelBeforeHold
            let previous = channelHolds.last?.channel ?? origin?.channel ?? .track
            if channelHolds.isEmpty { channelBeforeHold = nil }
            if wasLast && channel == target && previous != target {
                select(channel: previous)
                if channelHolds.isEmpty, let origin, origin.context == PagePreviewContext(padPage) {
                    viewPage = min(origin.page, seq.pages.count - 1)
                    spanView = origin.span
                    midiPreviewRange = origin.preview
                }
            }
        }
    }

    func tapChannel(_ target: Channel) {
        if closeWindowOnChannelDoubleTap(target), channel == target { return }
        select(channel: target)
    }

    func closeWindowOnChannelDoubleTap(_ target: Channel) -> Bool {
        let now = Date()
        if let last = mixTapAt, last.channel == target, now.timeIntervalSince(last.at) < 0.35 {
            if target == .master && masterWin != nil {
                mixTapAt = nil
                closeMasterWindow()
                return true
            }
            if target == .mix && mixerOpen {
                mixTapAt = nil
                mixerOpen = false
                return true
            }
        }
        mixTapAt = (target, now)
        return false
    }

    /// SAMPLER → STRETCH: таймстретч BEAT (WSOLA) или NORMAL (фазовый вокодер); новые ноты — новым алгоритмом.
    func setStretchBeat(_ on: Bool) {
        updateSettings { s in s.stretchBeat = on }
        publishAudio()
    }

    /// SAMPLER → WARP TO PROJECT BPM: у сэмплов с метками BPM файла идёт за темпом проекта.
    func setWarpProjectBpm(_ on: Bool) {
        updateSettings { s in s.warpProjectBpm = on }
        publishAudio()
    }

    func setQuantize(_ on: Bool) {
        updateSettings { s in s.record.quantize = on }
    }

    func setOverdub(_ on: Bool) {
        updateSettings { s in s.record.overdub = on }
    }

    /// SIDECHAIN SENDS: k — 0 Reverb, 1 Delay, 2 Drive.
    func setScSend(_ k: Int, _ on: Bool) {
        updateSettings { s in
            if k == 0 { s.scSends.rev = on }
            if k == 1 { s.scSends.dly = on }
            if k == 2 { s.scSends.drv = on }
        }
        publishAudio()
    }

    func scSend(_ k: Int) -> Bool {
        let s: SidechainSends = settings.scSends
        return k == 0 ? s.rev : (k == 1 ? s.dly : s.drv)
    }

    func setLevelRelative(_ on: Bool) {
        updateSettings { s in s.levelRelative = on }
        publishAudio()
    }

    /// SETTINGS → RANDOM: k — 0 DRUMS, 1 CHORDS, 2 AUTO SWING, 3 STEPS ALL TRACKS, 4 SAMPLES, 5 SHOW PART TYPE.
    func setRandom(_ k: Int, _ on: Bool) {
        updateSettings { s in
            switch k {
            case 0: s.randomDrums = on
            case 1: s.randomChords = on
            case 2: s.randomSwing = on
            case 4: s.randomSamples = on
            case 5: s.showPartType = on
            default: s.randomStepsAll = on
            }
        }
    }

    func setMorphReturn(_ k: Int) {
        updateSettings { s in s.morphReturn = k }
    }

    func setBackgroundAudio(_ on: Bool) {
        updateSettings { s in s.backgroundAudio = on }
    }

    /// MULTICORE: помощники звука в аудио-группе (AudioHost.refreshPool).
    func setMulticore(_ on: Bool) {
        updateSettings { s in s.multicore = on }
        audio.multicore = on
    }

    func setFxPictures(_ on: Bool) {
        updateSettings { s in s.fxPictures = on }
    }

    func setClearSampleLocks(_ on: Bool) {
        updateSettings { s in s.clearSampleLocks = on }
    }

    func setMixKey(_ on: Bool) {
        updateSettings { s in s.mixKey = on }
    }

    func setMixCrossfader(_ on: Bool) {
        updateSettings { s in s.mixCrossfader = on }
    }
}
