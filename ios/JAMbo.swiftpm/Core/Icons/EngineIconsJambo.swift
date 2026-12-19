import Foundation

// Иконки синтов ANALOG, FM, WTABLE, SUB (17–19, 24) — версия v3 прототипа (объект V3 в
// docs/icons/prototype/engine-previews-prototype.html): колонки с минимальной толщиной, без серой оси, одним
// основным цветом с прозрачностью. h, t, m, q — ручки 1.1–1.4, d — Decay (0…1).

extension EngineIcons {
    /// ANALOG: сверху волна A (WAVE A, 1.1), снизу B (WAVE B, 1.2), при смене пункта форма перетекает; B уходит
    /// по фазе с DETUNE (1.3); прозрачность A и B — по MIX (1.4), у преобладающей — полная.
    /// С модуляцией (am) B рисуется модулированной: SYNC — B сбрасывается с каждым периодом A и выше на AMOUNT
    /// (до 2 октав), FM — фаза B сдвигается волной A, RING — B переходит в A·B, AM — громкость B идёт за A; октава ниже (ao) — B вдвое медленнее.
    static func analogIcon(_ v: IconValues) -> [IconElement] {
        let ang = clamp(v.q) * Double.pi / 2
        let ga = cos(ang), gb = sin(ang), mx = Swift.max(ga, gb)
        let dd = v.m * v.m, sc = still * 0.16
        let waves = [0, 1, 2, 3]
        let kb: Double = v.ao ? 0.5 : 1
        let amt: Double = clamp(v.m)
        let am: Int = v.am
        let a = gen { u, _ in morph(waves, v.h * 3, u * 2 - sc) }
        let b = gen { u, _ in
            let pa: Double = u * 2 - sc
            if am == 1 {
                let r: Double = pa - pa.rounded(.down)
                return morph(waves, v.t * 3, r * kb * pow(2, amt * 2))
            }
            if am == 2 {
                let x: Double = morph(waves, v.h * 3, pa)
                return morph(waves, v.t * 3, pa * kb + amt * amt * x)
            }
            if am == 3 {
                let x: Double = morph(waves, v.h * 3, pa)
                let y: Double = morph(waves, v.t * 3, pa * kb)
                return y + (x * y - y) * amt
            }
            if am == 4 {
                let x: Double = morph(waves, v.h * 3, pa)
                let y: Double = morph(waves, v.t * 3, pa * kb)
                return y + y * amt * (x - 1) * 0.5
            }
            return morph(waves, v.t * 3, u * 2 * kb * (1 + 0.06 * dd) + 0.15 * dd - sc)
        }
        return [lane(a, IconLane(y0: 20, amp: 10.5, alpha: 0.15 + 0.85 * ga / mx)),
                lane(b, IconLane(y0: 44, amp: 10.5, alpha: 0.15 + 0.85 * gb / mx))]
    }

    /// FM: сверху модулятор (частота — RATIO, 1.1; искажается сам по FEEDBACK, 1.4), полупрозрачный; снизу несущая:
    /// глубина модуляции — INDEX (1.2), спадает вдоль иконки по CONTOUR (1.3) и Decay; в углу — отношение.
    static func fmIcon(_ v: IconValues) -> [IconElement] {
        let r = 0.5 * pow(16, v.h), idx = 2.5 * pow(clamp(v.t), 1.5)
        let k = v.m < 0.5 ? 2 * v.m : 1 + 8 * (v.m - 0.5)
        let dec = k * (1.6 - 1.3 * v.d)
        let fb = v.q * 1.4, sc = still * 0.2
        func modS(_ u: Double) -> Double {
            let a = tau * (u * 1.5 - sc) * r
            return sin(a + fb * sin(a))
        }
        let mod = gen { u, _ in modS(u) }
        let car = gen { u, _ in
            let ph = u * 1.5 - sc
            return sin(tau * ph + idx * exp(-u * dec) * modS(u))
        }
        let sn = Jambo.fmRatio(v.h)
        let whole = sn >= 1 && abs(sn - sn.rounded()) < 0.01
        let label = whole ? "×\(Int(sn.rounded()))" : "×" + String(format: "%.1f", sn)
        return [lane(mod, IconLane(y0: 13, amp: 7, alpha: 0.5)), lane(car, IconLane(y0: 38, amp: 14)),
                IconElement(text: label, x: 49, y: 61, size: 8)]
    }

    /// SUB: main pair above, independent octave-down amplitude below.
    static func subIcon(_ v: IconValues) -> [IconElement] {
        let q = clamp(v.q), level = clamp(v.t), fat = clamp(v.m), idx = 4 * clamp(v.h)
        let gain = pow(10, 1.2 * q), wet = Swift.min(1, q / 0.1), comp = 1 / tanh(gain)
        func grit(_ x: Double) -> Double { x + wet * (comp * tanh(gain * x) - x) }
        func main(_ k: Int, _ p: Double) -> Double {
            if k == 2 {
                let x = frac(p + 0.15)
                return x < 0.3 ? 2 * x / 0.3 - 1 : 1 - 2 * (x - 0.3) / 0.7
            }
            return shape(k < 2 ? k : k - 1, p)
        }
        let lo = Int(idx), hi = min(4, lo + 1)
        func wave(_ p: Double) -> Double { lerp(main(lo, p), main(hi, p), idx - Double(lo)) }
        let phase = still * 0.16, detune = pow(2, Jambo.subFat * fat / 1200)
        let a = gen { u, _ in grit(wave(2 * u - phase)) }
        let b = gen { u, _ in grit(wave((2 * u - phase) * detune)) }
        let sub = gen { u, _ in level * grit(shape(v.subShape == 2 ? 3 : v.subShape, u - phase / 2)) }
        return [lane(b, IconLane(y0: 20, amp: 10 * fat, alpha: 0.65 * fat)),
                lane(a, IconLane(y0: 20, amp: 10)),
                lane(sub, IconLane(y0: 46, amp: 10, alpha: 0.2 + 0.8 * level))]
    }
}

extension EngineIcons {
    /// Кадр встроенной BASIC прототипа: POSITION 0 → 0.5 → 1 — синус → пила → квадрат.
    static func basicFrame(_ pos: Double, _ p: Double) -> Double {
        let pp = clamp(pos)
        if pp < 0.5 { return lerp(shSine(p), shSaw(p), sstep(pp * 2)) }
        return lerp(shSaw(p), shSq(p), sstep((pp - 0.5) * 2))
    }

    /// WTABLE: текущий кадр таблицы (POSITION, 1.1, между кадрами — плавно); WARP (1.2) изгибает фазу, выше 50 % —
    /// синхронизация; UNISON (1.3) плавно добавляет бледные копии, DETUNE (1.4) разводит их по фазе.
    /// frame(position, phase) — значение кадра −1…1 (фаза — любое число, период 1).
    public static func wtableIcon(_ v: IconValues, _ frame: (Double, Double) -> Double) -> [IconElement] {
        let pos = v.h, warp = v.t, uni = v.m, det = v.q
        let sc = still * 0.2, cyc = 1.5
        let a = clamp(warp * 2)
        let sy = warp <= 0.5 ? 1 : 1 + (warp - 0.5) * 6
        func warpP(_ p: Double) -> Double { return pow(frac(p), 1 + 3 * a) * sy }
        func mk(_ off: Double) -> [Double] { return gen { u, _ in frame(pos, warpP(cyc * u - sc - off)) } }
        // Копии проявляются плавно по ходу UNISON (как в прототипе; сверка — EngineIconTests).
        let a3 = clamp(uni * 2), a5 = clamp(uni * 2 - 1)
        let d = det * 0.2 * (1 + 0.12 * sin(still * 1.7))
        var els: [IconElement] = []
        let ghosts: [(Double, Double)] = [(d, 0.3 * a3), (-d, 0.3 * a3), (d / 2, 0.3 * a5), (-d / 2, 0.3 * a5)]
        for (off, al) in ghosts where al > 0.01 {
            els.append(lane(mk(off), IconLane(y0: 32, amp: 22, alpha: al)))
        }
        els.append(lane(mk(0), IconLane(y0: 32, amp: 22)))
        return els
    }

    /// Кадр таблицы дорожки для wtableIcon: уровень 0 мипмапа, между кадрами и отсчётами — линейно.
    public static func tableFrame(_ tb: WtTable) -> (Double, Double) -> Double {
        return { pos, p in
            let size = tb.sizes[0]
            let data = tb.data[0]
            let fpos = clamp(pos) * Double(tb.frames - 1)
            let fi = Swift.min(Swift.max(0, tb.frames - 2), Int(fpos.rounded(.down)))
            let rowB = tb.frames > 1 ? fi + 1 : fi
            let ff = tb.frames > 1 ? fpos - Double(fi) : 0
            let x = frac(p) * Double(size)
            let j = Swift.min(size - 1, Int(x.rounded(.down)))
            let j1 = (j + 1) % size
            let fj = x - Double(j)
            func at(_ row: Int, _ k: Int) -> Double { return Double(data[row * size + k]) }
            let va = at(fi, j) + (at(fi, j1) - at(fi, j)) * fj
            let vb = at(rowB, j) + (at(rowB, j1) - at(rowB, j)) * fj
            return va + (vb - va) * ff
        }
    }

    /// Кадр таблицы показа (WtDisplay — 256 кадров) для wtableIcon: между кадрами и отсчётами — линейно.
    public static func displayFrame(_ d: WtDisplay) -> (Double, Double) -> Double {
        let frames: Int = WtDisplay.frames
        let size: Int = WtDisplay.size
        let data: [Float] = d.data
        return { pos, p in
            let fpos = clamp(pos) * Double(frames - 1)
            let fi = Swift.min(frames - 2, Int(fpos.rounded(.down)))
            let ff = fpos - Double(fi)
            let x = frac(p) * Double(size)
            let j = Swift.min(size - 1, Int(x.rounded(.down)))
            let j1 = (j + 1) % size
            let fj = x - Double(j)
            func at(_ row: Int, _ k: Int) -> Double { return Double(data[row * size + k]) }
            let va = at(fi, j) + (at(fi, j1) - at(fi, j)) * fj
            let vb = at(fi + 1, j) + (at(fi + 1, j1) - at(fi + 1, j)) * fj
            return va + (vb - va) * ff
        }
    }
}
