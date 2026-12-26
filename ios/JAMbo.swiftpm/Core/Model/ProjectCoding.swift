import Foundation

// Чтение проекта из JSON (S9a): недостающие поля — значения по умолчанию, неизвестные
// пропускаются, поле не того типа — тоже по умолчанию. Так файлы прежних версий открываются, когда в модели
// появляются новые поля. Запись — своя, по тем же ключам, что чтение (общий CaseKey — без перечислений CodingKeys: объём сборки, 18.11):
// новое поле модели — добавить в чтение, запись и список ключей в ProjectFileTests.testCodingKeysCoverAllFields.

extension KeyedEncodingContainer where Key == CaseKey {
    mutating func write<T: Encodable>(_ value: T, _ name: String) throws {
        try encode(value, forKey: CaseKey(name))
    }

    mutating func writeOptional<T: Encodable>(_ value: T?, _ name: String) throws {
        try encodeIfPresent(value, forKey: CaseKey(name))
    }
}

extension KeyedDecodingContainer where Key == CaseKey {
    func read<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try decode(type, forKey: CaseKey(name))
    }

    func readOptional<T: Decodable>(_ type: T.Type, _ name: String) throws -> T? {
        try decodeIfPresent(type, forKey: CaseKey(name))
    }

    /// Поле или значение по умолчанию.
    func value<T: Decodable>(_ name: String, _ def: T) -> T {
        return (try? decodeIfPresent(T.self, forKey: CaseKey(name))) ?? def
    }

    /// Необязательное поле (нет или не того типа — nil).
    func optional<T: Decodable>(_ name: String) -> T? {
        return (try? decodeIfPresent(T.self, forKey: CaseKey(name))) ?? nil
    }
}

extension ModAssign {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        lfo = c.value("lfo", 1)
        amount = c.value("amount", 0)
        track = c.optional("track")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(lfo, "lfo")
        try c.write(amount, "amount")
        try c.writeOptional(track, "track")
    }
}

extension Step {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        on = c.value("on", false)
        len = c.value("len", 1)
        notes = c.value("notes", [Int]())
        lens = c.optional("lens")
        vels = c.optional("vels")
        locks = c.value("locks", [String: Double]())
        sound = c.optional("sound")
        soundLocks = c.optional("soundLocks")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(on, "on")
        try c.write(len, "len")
        try c.write(notes, "notes")
        try c.writeOptional(lens, "lens")
        try c.writeOptional(vels, "vels")
        try c.write(locks, "locks")
        try c.writeOptional(sound, "sound")
        try c.writeOptional(soundLocks, "soundLocks")
    }
}

extension Track {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        id = c.value("id", Int.random(in: 0..<(1 << 31)))
        name = c.value("name", "")
        sample = c.value("sample", "")
        params = c.value("params", [String: Double]())
        clips = c.value("clips", Track.firstClips())
        slot = c.value("slot", 0)
        open = c.value("open", 0)
        mute = c.value("mute", false)
        solo = c.value("solo", false)
        stopped = c.value("stopped", false)
        folder = c.value("folder", Folder())
        slices = c.value("slices", [String: [SliceMark]]())
        warps = c.value("warps", [String: WarpInfo]())
        vol = c.value("vol", Params.volDef)
        trim = c.value("trim", 0)
        table = c.value("table", "")
        grain = c.value("grain", "")
        assigns = c.value("assigns", [String: ModAssign]())
        morphOrig = c.value("morphOrig", [String: Double]())
        morphOrigAssign = c.value("morphOrigAssign", [String: ModAssign?]())
        morphEdited = c.value("morphEdited", false)
        eq = c.value("eq", Eq())
        home = c.optional("home")
        midi = c.value("midi", TrackMidi())
        blocks = c.value("blocks", [ArrBlock]())
        color = c.value("color", ArrPalette.defaultColor)
        autos = c.value("autos", [ArrAutoLane]())
        drumStyle = DrumRhythm.styleIndex(c.value("drumStyle", 0))
        arp = c.value("arp", TrackArp())
        keyOctave = c.value("keyOctave", Scales.octaveDef)
        migrateAutos()
        dropLegacyLinks()
    }

    /// Запись — как прежняя синтезированная (home — только если есть; editBlock не пишется).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(id, "id")
        try c.write(name, "name")
        try c.write(sample, "sample")
        try c.write(params, "params")
        try c.write(clips, "clips")
        try c.write(slot, "slot")
        try c.write(open, "open")
        try c.write(mute, "mute")
        try c.write(solo, "solo")
        try c.write(stopped, "stopped")
        try c.write(folder, "folder")
        try c.write(slices, "slices")
        try c.write(vol, "vol")
        try c.write(trim, "trim")
        try c.write(table, "table")
        try c.write(grain, "grain")
        try c.write(assigns, "assigns")
        try c.write(morphOrig, "morphOrig")
        try c.write(morphOrigAssign, "morphOrigAssign")
        try c.write(morphEdited, "morphEdited")
        try c.write(eq, "eq")
        try c.writeOptional(home, "home")
        try c.write(midi, "midi")
        try c.write(blocks, "blocks")
        try c.write(color, "color")
        try c.write(autos, "autos")
        try c.write(warps, "warps")
        try c.write(drumStyle, "drumStyle")
        try c.write(arp, "arp")
        try c.write(keyOctave, "keyOctave")
    }
}

extension Clip {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        pages = c.value("pages", [Track.emptyPage()])
        length = c.value("length", Params.stepsPerPage)
        playFrom = c.value("playFrom", 0)
        playTo = c.value("playTo", 0)
        scale = c.optional("scale")
        root = c.optional("root")
        fx = c.optional("fx")
        src = c.optional("src")
        rate = c.optional("rate")
        importedInstrument = c.optional("importedInstrument")
    }

    /// Запись — как прежняя синтезированная (необязательные — только если есть).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(pages, "pages")
        try c.write(length, "length")
        try c.write(playFrom, "playFrom")
        try c.write(playTo, "playTo")
        try c.writeOptional(scale, "scale")
        try c.writeOptional(root, "root")
        try c.writeOptional(fx, "fx")
        try c.writeOptional(src, "src")
        try c.writeOptional(rate, "rate")
        try c.writeOptional(importedInstrument, "importedInstrument")
    }
}

extension SceneRow {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        name = c.value("name", "")
        repeats = c.value("repeats", 1)
        sourceName = c.optional("sourceName")
        sourceBPM = c.optional("sourceBPM")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(name, "name")
        try c.write(repeats, "repeats")
        try c.writeOptional(sourceName, "sourceName")
        try c.writeOptional(sourceBPM, "sourceBPM")
    }
}

extension Project {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        tracks = c.value("tracks", [Track]())
        version = c.value("version", 2)
        bpm = c.value("bpm", 120)
        scale = c.value("scale", 0)
        root = c.value("root", 0)
        fx = c.value("fx", Params.fxDefaults())
        fxAssigns = c.value("fxAssigns", [String: ModAssign]())
        master = c.value("master", MasterChain.defaultValues())
        satBypass = c.value("satBypass", false)
        cmpBypass = c.value("cmpBypass", false)
        clipBypass = c.value("clipBypass", false)
        limBypass = c.value("limBypass", false)
        outVol = c.value("outVol", 0)
        masterEq = c.value("masterEq", Eq())
        chanSeqs = c.value("chanSeqs", [Track.channel("MIX"), Track.channel("MST")])
        scenes = c.value("scenes", [SceneRow](repeating: SceneRow(), count: Params.patternSlots))
        rows = c.value("rows", 1)
        arrStart = c.value("arrStart", 0)
        arrEndStop = c.value("arrEndStop", false)
        plusCopy = c.value("plusCopy", false)
        files = c.value("files", [String: String]())
        sampleFades = c.value("sampleFades", [String: SampleFades]())
        roots = c.value("roots", [String: Int]())
        rowLoop = c.value("rowLoop", true)
        arrowSwitch = c.value("arrowSwitch", false)
        prevRow = c.value("prevRow", false)
        notice = c.optional("notice")
        arrange = c.value("arrange", Arrangement())
        gridHideSteps = c.value("gridHideSteps", false)
    }

    /// Запись — как прежняя синтезированная (notice — только если есть).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(version, "version")
        try c.write(bpm, "bpm")
        try c.write(scale, "scale")
        try c.write(root, "root")
        try c.write(fx, "fx")
        try c.write(fxAssigns, "fxAssigns")
        try c.write(master, "master")
        try c.write(satBypass, "satBypass")
        try c.write(cmpBypass, "cmpBypass")
        try c.write(clipBypass, "clipBypass")
        try c.write(limBypass, "limBypass")
        try c.write(outVol, "outVol")
        try c.write(masterEq, "masterEq")
        try c.write(tracks, "tracks")
        try c.write(chanSeqs, "chanSeqs")
        try c.write(scenes, "scenes")
        try c.write(rows, "rows")
        try c.write(arrStart, "arrStart")
        try c.write(arrEndStop, "arrEndStop")
        try c.write(plusCopy, "plusCopy")
        try c.write(files, "files")
        if !sampleFades.isEmpty { try c.write(sampleFades, "sampleFades") }
        try c.write(roots, "roots")
        try c.write(rowLoop, "rowLoop")
        try c.write(arrowSwitch, "arrowSwitch")
        try c.write(prevRow, "prevRow")
        try c.writeOptional(notice, "notice")
        try c.write(arrange, "arrange")
        try c.write(gridHideSteps, "gridHideSteps")
    }
}

extension EqBand {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        on = c.value("on", true)
        type = c.value("type", EqSpec.bell)
        freq = c.value("freq", 1000)
        gain = c.value("gain", 0)
        q = c.value("q", 0.71)
        slope = c.value("slope", 0)
        ms = c.value("ms", 0)
        dyn = c.value("dyn", -1)
        thr = c.value("thr", EqSpec.dynThrDef)
        range = c.value("range", EqSpec.dynRangeDef)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(on, "on")
        try c.write(type, "type")
        try c.write(freq, "freq")
        try c.write(gain, "gain")
        try c.write(q, "q")
        try c.write(slope, "slope")
        try c.write(ms, "ms")
        try c.write(dyn, "dyn")
        try c.write(thr, "thr")
        try c.write(range, "range")
    }
}

extension Eq {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        on = c.value("on", true)
        bands = c.value("bands", [EqBand?](repeating: nil, count: EqSpec.bands))
        // Сохранённые до 10 полос (8 мест) — дополнить пустыми.
        if bands.count > EqSpec.bands { bands.removeLast(bands.count - EqSpec.bands) }
        while bands.count < EqSpec.bands { bands.append(nil) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(on, "on")
        try c.write(bands, "bands")
    }
}

extension Folder {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        items = c.value("items", [FolderItem]())
        index = c.value("index", -1)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(items, "items")
        try c.write(index, "index")
    }
}

extension SliceMark {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CaseKey.self)
        at = c.value("at", 0)
        note = c.optional("note")
        role = c.optional("role")
        free = c.optional("free")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CaseKey.self)
        try c.write(at, "at")
        try c.writeOptional(note, "note")
        try c.writeOptional(role, "role")
        try c.writeOptional(free, "free")
    }
}
