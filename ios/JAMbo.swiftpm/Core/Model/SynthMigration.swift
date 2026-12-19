import Foundation

// Версия 4 (S12, этап 2): ручки своих движков после появления 1.4. Звук прежний, кроме суба ANALOG (убран; дорожки
// с SUB > 0 — в сообщении при открытии) и длины клика KICK (CLICK ≠ 50 % — до 1 мс короче или длиннее).
// Переводятся ручки дорожек и звуков перехода MIX, p-lock шагов, назначения LFO/ENV и пресеты (fmt < 3).

public enum SynthMigration {
    /// Ручки 1.1–1.4 (0…100) движка e после S12 по прежним 1.1–1.3; lostSub — у ANALOG был суб.
    public static func knobs(_ e: Int, _ h: Double, _ t: Double, _ m: Double) -> (h: Double, t: Double, m: Double,
                                                                                  p4: Double, lostSub: Bool) {
        switch e {
        case Jambo.drum:
            // CLICK — прежний уровень клика (он шёл от DRIVE).
            return (h, t, m, m, false)
        case Jambo.analog:
            // A и B — прежний WAVE, DETUNE — прежний (с 1.2 на 1.3), MIX 50 %; SUB пропадает.
            return (h, h, t, 50, m > 0)
        case Jambo.wtable:
            // UNISON до 25 % — один голос (середина пункта 1), выше — три (пункт 3); DETUNE — прежние центы.
            if m <= 25 { return (h, t, 100.0 / 6, 50, false) }
            let cents: Double = Jambo.wtUnisonOld * (m - 25) / 75
            return (h, t, 50, cents / Jambo.wtDetune * 100, false)
        default:
            return (h, t, m, 50, false)
        }
    }

    /// Ручки звука (дорожка, пресет): по движку звука; true — пропал суб ANALOG.
    @discardableResult
    static func params(_ sound: String, _ p: inout [String: Double]) -> Bool {
        guard let e = SynthKey.engine(sound) else { return false }
        let r = knobs(e, p["harm"] ?? 50, p["timbre"] ?? 50, p["morph"] ?? 50)
        p["harm"] = r.h
        p["timbre"] = r.t
        p["morph"] = r.m
        p["p4"] = r.p4
        return r.lostSub
    }

    /// P-lock шага, который звучит движком e: переводятся только поставленные ручки.
    static func locks(_ e: Int, _ l: inout [String: Double]) {
        let has: [Bool] = ["harm", "timbre", "morph"].map { l[$0] != nil }
        if !has.contains(true) { return }
        let r = knobs(e, l["harm"] ?? 0, l["timbre"] ?? 0, l["morph"] ?? 0)
        switch e {
        case Jambo.drum:
            if has[2] { l["p4"] = r.p4 }
        case Jambo.analog:
            l["timbre"] = has[0] ? r.t : nil
            l["morph"] = has[1] ? r.m : nil
        case Jambo.wtable:
            if has[2] {
                l["morph"] = r.m
                l["p4"] = r.p4
            }
        default:
            break
        }
    }

    /// Назначения LFO/ENV: ANALOG — DETUNE с 1.2 на 1.3, SUB снимается; WTABLE — UNISON → DETUNE;
    /// KICK — DRIVE ещё и на CLICK.
    static func assigns(_ e: Int, _ a: inout [String: ModAssign]) {
        switch e {
        case Jambo.drum:
            if let m = a["morph"] { a["p4"] = m }
        case Jambo.analog:
            a["morph"] = a["timbre"]
            a["timbre"] = nil
        case Jambo.wtable:
            a["p4"] = a["morph"]
            a["morph"] = nil
        default:
            break
        }
    }
}

extension Project {
    /// Версия 4: ручки своих движков (SynthMigration); дорожки, где пропал суб ANALOG, — в notice.
    mutating func migrateSynthKnobs() {
        var lost: [String] = []
        for i in 0..<tracks.count {
            var t = tracks[i]
            let e: Int? = SynthKey.engine(t.sample)
            if SynthMigration.params(t.sample, &t.params) { lost.append(t.name) }
            if let e = e { SynthMigration.assigns(e, &t.assigns) }
            if var h = t.home {
                SynthMigration.params(h.sample, &h.params)
                if let he = SynthKey.engine(h.sample) { SynthMigration.assigns(he, &h.assigns) }
                t.home = h
            }
            for k in 0..<t.clips.count {
                guard var c = t.clips[k] else { continue }
                if var src = c.src {
                    SynthMigration.params(src.sample, &src.params)
                    if let se = SynthKey.engine(src.sample) { SynthMigration.assigns(se, &src.assigns) }
                    c.src = src
                }
                for p in 0..<c.pages.count {
                    for s in 0..<c.pages[p].count {
                        let own: String? = c.pages[p][s].sound
                        guard let se = SynthKey.engine(own ?? t.sample) else { continue }
                        SynthMigration.locks(se, &c.pages[p][s].locks)
                    }
                }
                t.clips[k] = c
            }
            tracks[i] = t
        }
        if !lost.isEmpty { notice = "SUB removed (ANALOG): " + lost.joined(separator: ", ") }
    }
}

/// SUB: WAVE is a continuous morph. The lower oscillator has its own discrete shape.
public enum SubShape {
    public static let id = "sub.shape"
    public static let names = ["Sine", "Triangle", "Square"]
    static let mainNames = ["Sine", "Triangle", "Saw", "Square"]

    @inline(__always) public static func index(_ value: Double) -> Int {
        return value < 0.5 ? 0 : (value < 1.5 ? 1 : 2)
    }

    public static func next(_ value: Double, back: Bool = false) -> Double {
        return Double((index(value) + (back ? 2 : 1)) % 3)
    }

    static func waveLabel(_ percent: Double) -> String {
        let x = min(3, max(0, percent * 3 / 100))
        let name = mainNames[Int(x.rounded())]
        return "\(name)\n\(Int(percent.rounded()))%"
    }

    public static func levelLabel(_ percent: Double, shape: Int) -> String {
        return "\(names[index(Double(shape))])\n\(Int(percent.rounded()))%"
    }
}

enum SubMigration {
    static func wave(_ old: Double) -> Double {
        return old < 100.0 / 3 ? 25 : (old < 200.0 / 3 ? 75 : 100)
    }

    // Closest in-phase Triangle/Saw blend to the former Sharktooth (least-squares over one cycle).
    private static let anchors = [0.0, 100.0 / 3, (1 + 11.0 / 35) * 100 / 3, 200.0 / 3, 100]

    static func compactWave(_ old: Double) -> Double {
        let x = min(4, max(0, old / 25))
        let i = min(3, Int(x))
        return anchors[i] + (anchors[i + 1] - anchors[i]) * (x - Double(i))
    }

    static func value(_ old: Double, stepped: Bool) -> Double {
        return compactWave(stepped ? wave(old) : old)
    }

    static func params(_ values: inout [String: Double], stepped: Bool) {
        values["harm"] = value(values["harm"] ?? 50, stepped: stepped)
    }

    static func sound(_ sound: inout TrackSound, stepped: Bool) {
        if SynthKey.engine(sound.sample) == Jambo.sub { params(&sound.params, stepped: stepped) }
    }

    static func clip(_ clip: inout Clip, base: String, stepped: Bool) {
        let sample = clip.src?.sample ?? base
        if var own = clip.src {
            sound(&own, stepped: stepped)
            clip.src = own
        }
        for p in clip.pages.indices {
            for s in clip.pages[p].indices {
                let step = clip.pages[p][s]
                if SynthKey.engine(step.sound ?? sample) == Jambo.sub, let v = step.locks["harm"] {
                    clip.pages[p][s].locks["harm"] = value(v, stepped: stepped)
                }
            }
        }
    }

    static func lanes(_ lanes: inout [ArrAutoLane], stepped: Bool) {
        for k in lanes.indices where lanes[k].param == "harm" {
            let old = lanes[k].points
            var points: [ArrAutoPoint] = []
            var spare = max(0, ArrAutoLane.maxPoints - old.count)
            for i in old.indices {
                let b = old[i]
                if !stepped && i > 0 && spare > 0 {
                    let a = old[i - 1]
                    let cuts = a.y < b.y ? [0.25, 0.5, 0.75] : [0.75, 0.5, 0.25]
                    for cut in cuts where spare > 0 && b.x > a.x && cut > min(a.y, b.y) && cut < max(a.y, b.y) {
                        let x = a.x + (b.x - a.x) * (cut - a.y) / (b.y - a.y)
                        points.append(ArrAutoPoint(x: x, y: compactWave(cut * 100) / 100))
                        spare -= 1
                    }
                }
                points.append(ArrAutoPoint(x: b.x, y: value(b.y * 100, stepped: stepped) / 100))
            }
            lanes[k].points = points
        }
    }
}

extension Project {
    /// Translate the old WAVE positions in sounds, p-locks and arrangement curves once.
    mutating func migrateSub(stepped: Bool) {
        for i in tracks.indices {
            var track = tracks[i]
            var active = track.sound
            SubMigration.sound(&active, stepped: stepped)
            track.sound = active
            if var home = track.home {
                SubMigration.sound(&home, stepped: stepped)
                track.home = home
            }
            let base = track.home?.sample ?? track.sample
            for k in track.clips.indices {
                guard var clip = track.clips[k] else { continue }
                SubMigration.clip(&clip, base: base, stepped: stepped)
                track.clips[k] = clip
            }
            for k in track.blocks.indices {
                let blockSound = track.blocks[k].pattern?.src?.sample ?? base
                if var pattern = track.blocks[k].pattern {
                    SubMigration.clip(&pattern, base: base, stepped: stepped)
                    track.blocks[k].pattern = pattern
                }
                if SynthKey.engine(blockSound) == Jambo.sub { SubMigration.lanes(&track.blocks[k].autos, stepped: stepped) }
            }
            if SynthKey.engine(base) == Jambo.sub { SubMigration.lanes(&track.autos, stepped: stepped) }
            if SynthKey.engine(track.sample) == Jambo.sub, let value = track.morphOrig["harm"] {
                track.morphOrig["harm"] = SubMigration.value(value, stepped: stepped)
            }
            tracks[i] = track
        }
    }
}
