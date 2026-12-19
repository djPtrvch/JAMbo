import XCTest
@testable import Core

/// S12, этап 4: SUB — моно-бас (два основных и отдельный саб), проверка по свойствам.
final class SubEngineTests: XCTestCase {
    private static let tables = JamboTables()

    private func render(note: Double, _ k: [Double], frames: Int = 24000, shape: Int = 0) -> [Float] {
        let v = JamboVoice(tables: SubEngineTests.tables, sampleRate: 48000)
        v.subShape = shape
        v.trigger(engine: Jambo.sub, note: note, k[0], k[1], k[2], k[3], decay: 500, now: 0, tau: 0)
        var out = [Float](repeating: 0, count: frames)
        out.withUnsafeMutableBufferPointer { b in
            var pos = 0
            while pos < frames {
                let n = min(24, frames - pos)
                v.render(b.baseAddress! + pos, n, driftRatio: 1)
                pos += n
            }
        }
        return out
    }

    func testTable() {
        let e = SynthEngines.engine(24)
        XCTAssertEqual(e?.name, "SUB")
        XCTAssertEqual(e?.decay, false)
        XCTAssertTrue(Jambo.mono(Jambo.sub))
        let g = Params.grid(sound: "mi:24")
        XCTAssertNil(g[0].steps)
        XCTAssertEqual(g[0].format(100.0 / 3), "Triangle\n33%")
        XCTAssertEqual(g[0].format(100), "Square\n100%")
        XCTAssertEqual([g[1].label, g[2].label, g[3].label], ["Sub", "Fat", "Grit"])
        var t = Track(index: 0)
        t.setSynth(24)
        XCTAssertEqual(t.params["timbre"], 40, "SUB при выборе — 40 %")
        XCTAssertEqual(t.params["morph"], 0)
        XCTAssertEqual(t.params["p4"], 0)
    }

    /// Ручки 0 / 50 / 100 %, ноты C0–C6: NaN нет, пик ≤ 0 dBFS.
    func testFiniteAndPeak() {
        var worst: Float = 0
        for note in [12.0, 36, 60, 84] {
            for w in [0.1, 0.5, 0.9] {
                for a in [0.0, 0.5, 1] {
                    let x = render(note: note, [w, a, 1 - a, a], frames: 12000)
                    XCTAssertFalse(x.contains { !$0.isFinite })
                    worst = max(worst, x.map(abs).max() ?? 0)
                }
            }
        }
        print(String(format: "SUB peak: %.1f dBFS", 20 * log10(worst)))
        XCTAssertLessThanOrEqual(worst, 1)
    }

    /// Key Reset: каждая нота звучит одинаково (фазы с нуля).
    func testKeyReset() {
        let a = render(note: 36, [0.5, 0.4, 0, 0], frames: 4800)
        let b = render(note: 36, [0.5, 0.4, 0, 0], frames: 4800)
        XCTAssertEqual(a, b)
        XCTAssertLessThan(abs(a[0]), 0.01, "вход ноты плавный")
    }

    /// Новая нота на звучащей SUB: фазы генераторов продолжаются (сброс давал щелчок), буфер децимации не сбрасывается —
    /// стык на уровне движка без скачка.
    func testPhaseGoesOn() {
        let v = JamboVoice(tables: SubEngineTests.tables, sampleRate: 48000)
        v.trigger(engine: Jambo.sub, note: 36, 0.5, 0.4, 0, 0, decay: 500, now: 0, tau: 0)
        var out = [Float](repeating: 0, count: 12000)
        out.withUnsafeMutableBufferPointer { b in
            var pos = 0
            while pos < 12000 {
                if pos == 6000 { v.trigger(engine: Jambo.sub, note: 43, 0.5, 0.4, 0, 0, decay: 500, now: 0, tau: 0) }
                let n = min(24, 12000 - pos)
                v.render(b.baseAddress! + pos, n, driftRatio: 1)
                pos += n
            }
        }
        var steady: Float = 0
        for i in 2000..<6000 { steady = max(steady, abs(out[i] - out[i - 1])) }
        for i in 9000..<12000 { steady = max(steady, abs(out[i] - out[i - 1])) }
        var seam: Float = 0
        for i in 6000..<6200 { seam = max(seam, abs(out[i] - out[i - 1])) }
        XCTAssertLessThanOrEqual(seam, steady * 1.2 + 1e-4)
    }

    /// SUB подмешивает нижний осциллятор: 0 — только основной (110 Гц), 100 % — основной и октавой ниже (55 Гц).
    func testSubOctave() {
        func mag(_ x: [Float], _ f: Double) -> Double {
            var re = 0.0, im = 0.0
            for i in 4800..<x.count {
                let a: Double = 2 * Double.pi * f * Double(i) / 48000
                re += Double(x[i]) * cos(a)
                im += Double(x[i]) * sin(a)
            }
            return (re * re + im * im).squareRoot() / Double(x.count - 4800)
        }
        // Треугольник A2 (110 Гц): OSC1 — 110, OSC2 — 55.
        let off = render(note: 45, [0.1, 0, 0, 0], frames: 48000)
        let on = render(note: 45, [0.1, 1, 0, 0], frames: 48000)
        XCTAssertLessThan(mag(off, 55), mag(off, 110) * 0.01, "SUB 0 — нижнего нет")
        XCTAssertGreaterThan(mag(on, 55), mag(on, 110) * 0.5, "SUB 100 % — нижний подмешан")
        XCTAssertGreaterThan(mag(on, 110), mag(off, 110) * 0.3, "основной остаётся")
    }

    func testFatAddsSecondMainAndDoesNotDetuneTheSub() {
        func magnitude(_ audio: [Float], _ frequency: Double) -> Double {
            var real = 0.0, imag = 0.0
            for i in audio.indices {
                let phase = 2 * Double.pi * Double(i) / Double(audio.count)
                let sample = Double(audio[i]) * (0.5 - 0.5 * cos(phase))
                let angle = 2 * Double.pi * frequency * Double(i) / 48000
                real += sample * cos(angle)
                imag += sample * sin(angle)
            }
            return hypot(real, imag)
        }
        let low = 27.5, f0 = 55.0, detuned = f0 * pow(2, 35.0 / 1200)
        let thin = render(note: 33, [0, 1, 0, 0], frames: 192000)
        let fat = render(note: 33, [0, 1, 1, 0], frames: 192000)
        XCTAssertLessThan(magnitude(thin, detuned), magnitude(thin, f0) * 0.02)
        XCTAssertGreaterThan(magnitude(fat, detuned), magnitude(fat, f0) * 0.95)
        XCTAssertGreaterThan(magnitude(fat, low), magnitude(fat, 0.5 * detuned) * 5)
        XCTAssertGreaterThan(magnitude(fat, low), magnitude(fat, f0) * 0.9)
        let off = render(note: 33, [0, 0, 1, 0], frames: 192000)
        XCTAssertLessThan(magnitude(off, low), magnitude(off, f0) * 0.001)
    }

    func testShapeCrossfadeWhileChangingAllControls() {
        let v = JamboVoice(tables: Self.tables, sampleRate: 48000)
        v.trigger(engine: Jambo.sub, note: 24, 0, 1, 0, 0, decay: 500, now: 0, tau: 0)
        var out = [Float](repeating: 0, count: 9600)
        out.withUnsafeMutableBufferPointer { b in
            for pos in stride(from: 0, to: b.count, by: 24) {
                if pos == 4800 {
                    v.subShape = 2
                    v.set(note: 24, 1, 0.6, 0.6, 0.7, decay: 500)
                }
                v.render(b.baseAddress! + pos, 24, driftRatio: 1)
            }
        }
        XCTAssertLessThan(abs(out[4800] - out[4799]), 0.015)
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
        let defaultSub = render(note: 45, [0, 1, 0, 0])
        XCTAssertNotEqual(defaultSub, render(note: 45, [0, 1, 0, 0], shape: 1))
        XCTAssertNotEqual(defaultSub, render(note: 45, [0, 1, 0, 0], shape: 2))
    }

    func testPresetAndLegacyWavePositions() throws {
        var p = Project()
        p.version = 10
        p.tracks[0].setSynth(Jambo.sub)
        p.tracks[0].params["harm"] = 50
        p.tracks[0].pages[0][0].locks["harm"] = 90
        p.repair()
        XCTAssertEqual(p.tracks[0].params["harm"] ?? 0, 200.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(p.tracks[0].pages[0][0].locks["harm"], 100)
        p.repair()
        XCTAssertEqual(p.tracks[0].params["harm"] ?? 0, 200.0 / 3, accuracy: 1e-12)

        let old = Data(#"{"sound":"mi:24","params":{"harm":10},"fmt":5}"#.utf8)
        let oldPreset = try JSONDecoder().decode(SynthPreset.self, from: old)
        XCTAssertEqual(oldPreset.value("harm"), 100.0 / 3)
        XCTAssertEqual(oldPreset.value(SubShape.id), 0)
        p.tracks[0].params[SubShape.id] = 2
        let saved = try XCTUnwrap(p.tracks[0].preset(named: "SUB square"))
        let loaded = try JSONDecoder().decode(SynthPreset.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(loaded.value(SubShape.id), 2)
        let packed = NoteLocks(loaded.params)
        XCTAssertNotEqual(packed.mask & (1 << VoiceParam.subShape), 0)
        XCTAssertEqual(packed.vals.21, 2)
        XCTAssertEqual(MemoryLayout.size(ofValue: packed.vals), VoiceParam.count * MemoryLayout<Float>.stride)
        var t = Track(index: 1)
        t.applyItem(FolderItem(preset: loaded))
        XCTAssertEqual(t.params[SubShape.id], 2)
    }

    func testFiveWaveProjectAndAutomationMigration() throws {
        var project = Project()
        project.version = 11
        project.tracks[0].setSynth(Jambo.sub)
        project.tracks[0].params["harm"] = 25
        project.tracks[0].pages[0][0].locks["harm"] = 75
        project.tracks[0].placeBlock(ArrBlock(clip: 0, start: 0, length: 16))
        project.tracks[0].setAuto("harm", [ArrAutoPoint(x: 0, y: 0), ArrAutoPoint(x: 16, y: 1)])
        project.repair()
        XCTAssertEqual(project.tracks[0].params["harm"], 100.0 / 3)
        XCTAssertEqual(project.tracks[0].pages[0][0].locks["harm"], 200.0 / 3)
        let lane = try XCTUnwrap(project.tracks[0].blocks[0].autos.first)
        XCTAssertEqual(lane.points.map(\.x), [0, 4, 8, 12, 16])
        XCTAssertEqual(lane.value(at: 8) ?? 0, (1 + 11.0 / 35) / 3, accuracy: 1e-12)
        let data = Data(#"{"sound":"mi:24","params":{"harm":50},"fmt":6}"#.utf8)
        let preset = try JSONDecoder().decode(SynthPreset.self, from: data)
        XCTAssertEqual((preset.value("harm") ?? 0) / 100, (1 + 11.0 / 35) / 3, accuracy: 1e-12)
    }

    /// GRIT: 0 — прозрачно (пик как без насыщения), 100 % — больше гармоник при том же пике.
    func testGrit() {
        let clean = render(note: 45, [0.1, 0, 0, 0])
        let dirty = render(note: 45, [0.1, 0, 0, 1])
        func rms(_ x: [Float]) -> Float { (x[4800...].map { $0 * $0 }.reduce(0, +) / Float(x.count - 4800)).squareRoot() }
        XCTAssertGreaterThan(rms(dirty), rms(clean) * 1.2, "насыщение — плотнее")
        XCTAssertLessThanOrEqual(dirty.map(abs).max() ?? 2, 1)
    }

    /// Алиасинг: пила C6 (только OSC1) — посторонние составляющие ниже −60 dBc.
    func testAliasing() {
        let x = render(note: 84, [2.0 / 3, 0, 0, 0], frames: 4800 + 16384)
        let db = SynthKnobsTests.nonHarmonicDbc(Array(x[4800..<(4800 + 16384)]), f0: 440 * pow(2, 15 / 12.0))
        print(String(format: "SUB saw C6 aliasing: %.1f dBc", db))
        XCTAssertLessThan(db, -60)
    }

    /// Новая нота на звучащей (моно): без щелчка — в голосах синта огибающая с текущего уровня, в движке — хвост
    /// прошлой ноты за ~2 мс.
    func testLegatoWithoutClick() throws {
        let c = AudioCore(master: false)
        var p = Project()
        p.tracks[0].setSynth(24)
        p.tracks[0].vol = 0
        c.installSynth()
        c.publish(p)
        c.events.push(.noteOn(track: 0, note: 36, id: 1, velocity: 1))
        var l = [Float](repeating: 0, count: 256), r = l
        var y: [Float] = []
        for _ in 0..<40 {
            c.render(frames: 256, left: &l, right: &r)
            y += l
        }
        c.events.push(.noteOn(track: 0, note: 43, id: 2, velocity: 1))
        for _ in 0..<60 {
            c.render(frames: 256, left: &l, right: &r)
            y += l
        }
        // Крутизна самих нот: старой — до стыка, новой (выше на квинту) — после установления.
        var steady: Float = 0
        for i in 4000..<10240 { steady = max(steady, abs(y[i] - y[i - 1])) }
        for i in 16000..<25000 { steady = max(steady, abs(y[i] - y[i - 1])) }
        var seam: Float = 0
        for i in 10240..<10900 { seam = max(seam, abs(y[i] - y[i - 1])) }
        XCTAssertLessThanOrEqual(seam, steady * 1.5 + 1e-4)
        XCTAssertEqual(c.sampler.synth?.activeCount, 1, "моно: один голос")
    }

    /// Секвенсор ставит ноты заранее (на будущий кадр): монофоничный голос доигрывает прошлую ноту до кадра новой,
    /// а не молчит с вызова — иначе обрыв хвоста перед каждой нотой (щелчок, найден на iPad). Сцена с iPad: SUB,
    /// треугольник, Attack 0, Decay 500 мс, ноты через 3–4 шага при 126 BPM.
    func testNoGapBeforeSequencedNote() {
        let c = AudioCore(master: false)
        var p = Project()
        p.bpm = 126
        p.tracks[0].setSynth(24)
        p.tracks[0].vol = 0
        p.tracks[0].params["timbre"] = 36
        p.tracks[0].params["morph"] = 43
        p.tracks[0].params["attack"] = 0
        p.tracks[0].params["decay"] = 500
        for s in [4, 7, 10, 14] {
            p.tracks[0].pages[0][s].on = true
            p.tracks[0].pages[0][s].notes = [48]
        }
        c.installSynth()
        c.publish(p)
        c.events.push(.tempo(126))
        c.events.push(.play(true))
        var l = [Float](repeating: 0, count: 256), r = l
        var y: [Float] = []
        for _ in 0..<720 {
            c.render(frames: 256, left: &l, right: &r)
            y += l
        }
        // Верхние частоты — вторая разность: на стыках не больше, чем у атаки после тишины (первая нота).
        var hf = [Float](repeating: 0, count: y.count)
        for i in 2..<y.count { hf[i] = abs(y[i] - 2 * y[i - 1] + y[i - 2]) }
        let step = Int((48000 * 60 / 126.0 / 4).rounded())
        let first: Float = hf[(4 * step - 100)..<(4 * step + 400)].max() ?? 0
        for s in [7, 10, 14, 20, 23, 26, 30] {
            let w: Float = hf[(s * step - 500)..<(s * step + 400)].max() ?? 0
            XCTAssertLessThanOrEqual(w, first * 1.2, "шаг \(s): стык без обрыва")
        }
    }

    /// Нагрузка: 8 голосов, 1 с.
    func testLoad() {
        let t0 = Date()
        for k in 0..<8 { _ = render(note: 36 + Double(k), [0.5, 0.4, 0.5, 0.5], frames: 48000) }
        print(String(format: "SUB: 8 voices — %.1f%% of one core", Date().timeIntervalSince(t0) * 100))
    }
}
