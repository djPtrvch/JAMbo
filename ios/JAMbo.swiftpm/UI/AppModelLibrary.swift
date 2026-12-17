import Core
import JAMboAudio
import Foundation

// Библиотека (S11b): браузер на месте центра — из меню звука (LOAD, SAVE пресета, TABLE)
// и редактора сэмпла (LOAD, SAVE сэмпла). Тап по сэмплу или пресету — звук дорожки (в её папке остаётся только он),
// удержание — выбор нескольких (LOAD — все в папку дорожки), для зажатых шагов — их звук. IMPORT — аудио, .jambopreset и
// .zip из «Файлов» в открытую папку; EXPORT — файл или .zip (S11c). SAVE HERE — пресет синта или сэмпл в открытую
// папку (имя занято — OVERWRITE / SAVE AS).
// Дерево — Library.json (запись в очереди сохранения), сэмплы — в Samples.

/// Таблица WAV, для которой спрашивают размер кадра.
struct TableImport: Equatable {
    let name: String
    let folder: String
    let data: Data
    let wav: WavTable
}

/// Что делает браузер.
enum BrowserMode: Equatable {
    /// Загрузка на дорожку или на зажатые шаги.
    case load(steps: [Int])
    /// LOAD TABLE (у дорожки с WTABLE): папки и таблицы (S11b4).
    case loadTable
    case savePreset
    case saveSample(String)
    /// REF аранжировщика (S15g): тап по сэмплу или IMPORT — референс проекта.
    case ref
    /// SOURCE (у дорожки с GRANULAR): тап по сэмплу или IMPORT — сэмпл GRANULAR дорожки.
    case source
}

extension AppModel {
    // MARK: — окно

    /// Библиотека с диска (один раз за запуск) — до любой правки: правка пустой библиотеки в памяти затёрла бы файл.
    func ensureLibrary() {
        if libraryLoaded { return }
        library = libraryStore.load()
        libraryLoaded = true
    }

    func openBrowser(_ m: BrowserMode) {
        ensureLibrary()
        rememberProjectMarks()
        browser = m
        libPicked = nil
        libNote = ""
        if !library.isFolder(libFolder) { libFolder = Library.root }
        pruneTableCacheForOpenFolder()
        patternView = false
        editorOpen = false
        eqView = false
        closeRoll()
        closeArrange()
        closeMasterWindowShown()
        soundMenu = nil
    }

    func closeBrowser() {
        let wasRef: Bool = browser == .ref
        browser = nil
        libPicked = nil
        stopLibraryPreview()
        // Браузер REF открыт из аранжировщика — ✕ возвращает в него.
        if wasRef && !arrangeView { toggleArrange() }
    }

    var tableMode: Bool { return browser == .loadTable }

    var saveMode: Bool {
        guard let b = browser else { return false }
        switch b {
        case .savePreset, .saveSample: return true
        default: return false
        }
    }

    /// Шаги, на которые загружается звук (меню звука шагов).
    var browserSteps: [Int] {
        if case .load(let s) = browser { return s }
        return []
    }

    /// Строки открытой папки: в LOAD TABLE — папки и таблицы (в корне — BUILT-IN TABLES), иначе — всё, кроме таблиц.
    var libItems: [LibNode] {
        if tableMode {
            if libFolder == LibraryBuiltins.folderId { return LibraryBuiltins.tables }
            let list: [LibNode] = library.children(libFolder).filter { $0.kind == .folder || $0.kind == .table }
            return libFolder == Library.root ? [LibraryBuiltins.folder] + list : list
        }
        // REF и SOURCE — только папки и сэмплы.
        if browser == .ref || browser == .source {
            return library.children(libFolder).filter { $0.kind == .folder || $0.kind == .sample }
        }
        return library.children(libFolder).filter { $0.kind != .table }
    }

    /// Путь: LIBRARY (TABLES) / папка / …
    var libPath: String {
        let head: String = tableMode ? "TABLES" : "LIBRARY"
        if libFolder == LibraryBuiltins.folderId { return head + "  /  " + LibraryBuiltins.folder.name }
        let names: [String] = library.path(libFolder).map { $0.name }
        return ([head] + names).joined(separator: "  /  ")
    }

    func libEnter(_ id: String) {
        if libPicked != nil { return }
        libFolder = id
        pruneTableCacheForOpenFolder()
    }

    func libUp() {
        if libFolder == LibraryBuiltins.folderId {
            libFolder = Library.root
        } else if let n = library.node(libFolder) {
            libFolder = n.parent
        }
        libPicked = nil
        pruneTableCacheForOpenFolder()
    }

    /// Правка дерева: сразу на экране, запись файла — в очереди сохранения.
    /// Свои папки открытой папки, которые можно переставлять (в BUILT-IN TABLES — нет).
    var libMovableFolders: [LibNode] {
        if libFolder == LibraryBuiltins.folderId { return [] }
        return library.movableFolders(libFolder)
    }

    /// Перетаскивание папки в списке: новый порядок папок открытой папки (общий для LOAD, LOAD TABLE, SAVE).
    func libMoveFolder(_ from: Int, to: Int) {
        let parent: String = libFolder
        libEdit { $0.moveFolder(parent, from: from, to: to) }
    }

    /// Нарезка и варпинг сэмпла в редакторе — в библиотеку (LibraryMarks.swift): тот же сэмпл, загруженный позже на
    /// любую дорожку и в любой проект, получает их. Запись на диск — через секунду после правки.
    func rememberEditorMarks() {
        guard editorOpen, channel == .track, selectedTrack < project.tracks.count else { return }
        let key: String = editorKey
        if key.isEmpty || SynthKey.engine(key) != nil { return }
        ensureLibrary()
        if !library.remember(key, track.sampleMarks(key)) { return }
        if marksSaveDue { return }
        marksSaveDue = true
        Later.run(1.0) {
            self.marksSaveDue = false
            self.libEdit { _ in }
        }
    }

    /// Нарезка и варпинг всех сэмплов открытого проекта — в библиотеку, если там их ещё нет (поставлены до этой
    /// сборки или без редактора); сэмпл в редакторе — всегда как сейчас.
    func rememberProjectMarks() {
        var changed: Bool = false
        for t in project.tracks {
            var keys: Set<String> = Set(t.slices.keys)
            keys.formUnion(t.warps.keys)
            for k in keys where library.marks[k] == nil {
                if library.remember(k, t.sampleMarks(k)) { changed = true }
            }
        }
        if editorOpen, channel == .track, !editorKey.isEmpty {
            if library.remember(editorKey, track.sampleMarks(editorKey)) { changed = true }
        }
        if changed { libEdit { _ in } }
    }

    func libEdit(_ change: (inout Library) -> Void) {
        ensureLibrary()
        change(&library)
        let lib: Library = library
        let store: LibraryStore = libraryStore
        saveQueue.async { _ = store.save(lib) }
    }

    func libNewFolder(_ name: String) {
        let into: String = libFolder == LibraryBuiltins.folderId ? Library.root : libFolder
        libEdit { $0.createFolder(into, name) }
    }

    /// Новое имя сэмпла — и в проекте (окно сэмпла и редактор показывают имя из проекта; без записи в UNDO).
    func libRename(_ id: String, _ name: String) {
        libEdit { $0.rename(id, to: name) }
        guard let n = library.node(id), n.kind == .sample, let key = n.key, project.files[key] != nil else { return }
        let shown: String = n.name
        mutatePlay({ p in p.files[key] = shown }, publish: false)
    }

    func libDelete(_ id: String) {
        libEdit { $0.remove(id) }
        libPicked?.remove(id)
    }

    // MARK: — загрузка

    /// Звук дорожки сейчас — этот узел (подсветка).
    func libIsCurrent(_ n: LibNode) -> Bool {
        if browser == .ref { return n.kind == .sample && n.key != nil && n.key == project.arrange.ref?.key }
        if browser == .source { return n.kind == .sample && n.key != nil && n.key == track.grain }
        guard channel == .track, libPicked == nil, !saveMode else { return false }
        let t: Track = track
        switch n.kind {
        case .table: return tableMode && t.table == (n.key ?? "")
        case .sample: return !tableMode && n.key != nil && t.sample == n.key
        case .preset: return !tableMode && t.sample == n.preset?.sound && t.presetName == n.name
        case .folder: return false
        }
    }

    /// Тап по строке: папка — войти; в выборе — отметить; иначе — загрузить.
    func libTap(_ n: LibNode) {
        if n.kind == .folder {
            libEnter(n.id)
            return
        }
        if tableMode {
            guard n.kind == .table, let key = n.key else { return }
            if libPicked != nil {
                if libPicked!.contains(n.id) { libPicked!.remove(n.id) } else { libPicked!.insert(n.id) }
                return
            }
            libUseTable(key, name: n.name)
            return
        }
        if browser == .ref {
            libUseRef(n)
            return
        }
        if browser == .source {
            libUseSource(n)
            return
        }
        guard case .load(let steps) = browser, channel == .track else { return }
        if libPicked != nil {
            if libPicked!.contains(n.id) { libPicked!.remove(n.id) } else { libPicked!.insert(n.id) }
            return
        }
        let i: Int = selectedTrack
        if n.kind == .sample, let key = n.key {
            libUseSamples([(key, n.name)]) { [weak self] ok in
                guard let self = self, ok, i < self.project.tracks.count else { return }
                let clear: Bool = self.settings.clearSampleLocks
                let mk: SampleMarks? = self.library.marks[key]
                self.edit { p in
                    p.tracks[i].applyMarks(key, mk)
                    if steps.isEmpty {
                        p.tracks[i].setFolder([FolderItem(sample: key)])
                        if clear { p.tracks[i].clearSampleLocks() }
                    } else {
                        p.tracks[i].addSamplesQuiet([key])
                        p.tracks[i].setStepSound(steps, key)
                    }
                }
                self.libNote = (steps.isEmpty ? self.trackLabel(i) : AppModel.stepsLabel(steps)) + ": " + n.name
                    + (mk != nil ? " · slices and warp restored" : "")
            }
        } else if n.kind == .preset, let p = n.preset, steps.isEmpty {
            let clear: Bool = settings.clearSampleLocks
            edit { pr in
                pr.tracks[i].setFolder([FolderItem(preset: p)])
                if clear { pr.tracks[i].clearSampleLocks() }
            }
            libNote = trackLabel(i) + ": " + n.name
        }
    }

    /// Удержание сэмпла или пресета — выбор нескольких (в загрузке на дорожку); в LOAD TABLE — таблиц.
    func libHold(_ n: LibNode) {
        guard libPicked == nil else { return }
        let ok: Bool = tableMode ? n.kind == .table : (n.kind == .sample || n.kind == .preset) && browser == .load(steps: [])
        if ok { libPicked = [n.id] }
    }

    /// SELECT ALL в выборе нескольких: все сэмплы и пресеты папки (в LOAD TABLE — таблицы).
    func libPickAll() {
        guard libPicked != nil else { return }
        let ids: [String] = libItems.filter { tableMode ? $0.kind == .table : ($0.kind == .sample || $0.kind == .preset) }.map { $0.id }
        libPicked = Set(ids)
    }

    /// LOAD выбора: в папке дорожки — только отмеченные (по порядку списка), первый звучит; SETTINGS → SAMPLER →
    /// CLEAR SAMPLE LOCKS — сэмпл-локи дорожки снимаются. Затем браузер закрывается.
    func libLoadPicked() {
        guard let picked = libPicked else { return }
        if tableMode {
            libLoadPickedTables(picked)
            return
        }
        let list: [LibNode] = library.children(libFolder).filter { $0.kind != .folder && picked.contains($0.id) }
        let i: Int = selectedTrack
        var samples: [(String, String)] = []
        for n in list where n.kind == .sample {
            if let k = n.key { samples.append((k, n.name)) }
        }
        libUseSamples(samples) { [weak self] _ in
            guard let self = self, i < self.project.tracks.count else { return }
            var items: [FolderItem] = []
            for n in list {
                if n.kind == .sample, let k = n.key, self.store.data(k) != nil { items.append(FolderItem(sample: k)) }
                if n.kind == .preset, let p = n.preset { items.append(FolderItem(preset: p)) }
            }
            self.libPicked = nil
            if items.isEmpty { return }
            let clear: Bool = self.settings.clearSampleLocks
            let marks: [String: SampleMarks] = self.library.marks
            self.edit { p in
                for it in items { if let k = it.sample { p.tracks[i].applyMarks(k, marks[k]) } }
                p.tracks[i].setFolder(items)
                if clear { p.tracks[i].clearSampleLocks() }
            }
            // LOAD выбора закрывает браузер (решение пользователя).
            self.closeBrowser()
        }
    }

    /// Сэмплы библиотеки — в память (с диска, в фоне) и в проект (имя, высота); done(true) — все есть.
    func libUseSamples(_ list: [(String, String)], done: @escaping @MainActor (Bool) -> Void) {
        let need: [String] = list.map { $0.0 }.filter { store.data($0) == nil }
        let dir: URL = store.dir
        Task.detached(priority: .userInitiated) {
            var found: [(String, SampleData, Int?)] = []
            for k in need {
                if let d = SampleStore.read(key: k, dir: dir) { found.append((k, d, PitchDetect.root(d))) }
            }
            let result = found
            await MainActor.run {
                for (k, d, _) in result { self.store.add(k, d) }
                if !result.isEmpty { self.samplesVersion += 1 }
                let ok: Bool = list.allSatisfy { self.store.data($0.0) != nil }
                if !ok { self.libNote = "This sample is no longer stored on this iPad" }
                let present: [(String, String)] = list.filter { self.store.data($0.0) != nil }
                if !present.isEmpty {
                    // Имя (нынешнее имя в библиотеке) и высота — в проект (без записи в UNDO: проекту они нужны, пока звук на
                    // дорожке).
                    self.mutatePlay({ p in
                        for (k, name) in present { p.files[k] = name }
                        for (k, _, r) in result { if let r = r, p.roots[k] == nil { p.roots[k] = r } }
                    }, publish: true)
                }
                done(ok)
            }
        }
    }

    func trackLabel(_ i: Int) -> String {
        let name: String = i < project.tracks.count ? project.tracks[i].name : "\(i + 1)"
        return "Track " + name
    }

    static func stepsLabel(_ steps: [Int]) -> String {
        return "Step " + steps.map { String($0 + 1) }.joined(separator: ", ")
    }

    // MARK: — IMPORT

    /// IMPORT: выбор файлов (тот же fileImporter; в LOAD TABLE — таблицы WAV, S11b4).
    func chooseLibraryFiles() {
        importingLibrary = true
        importingProject = false
        importingHeads = false
        importingPhones = false
        importing = true
    }

    /// IMPORT в открытую папку (S11c): аудио, пресеты .jambopreset и архивы .zip (папки
    /// восстанавливаются); прочее — пропускается.
    func libImport(_ urls: [URL]) {
        if tableMode {
            libImportTables(urls)
            return
        }
        if browser == .ref {
            refImport(urls)
            return
        }
        if browser == .source {
            sourceImport(urls)
            return
        }
        let into: String = libFolder == LibraryBuiltins.folderId ? Library.root : libFolder
        let dir: URL = store.dir
        Task.detached(priority: .userInitiated) {
            var files: [(String, Data)] = []
            var big: [String] = []
            for u in urls {
                let access = u.startAccessingSecurityScopedResource()
                defer { if access { u.stopAccessingSecurityScopedResource() } }
                // Архив больше предела не читается в память.
                let size: Int = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if u.pathExtension.lowercased() == "zip" && size > Zip.totalLimit {
                    big.append(u.lastPathComponent)
                    continue
                }
                if let d = try? Data(contentsOf: u) { files.append((u.lastPathComponent, d)) }
            }
            let read = files
            let tooBig = big
            if !tooBig.isEmpty { await MainActor.run { self.warnZip(tooBig, skipped: 0) } }
            // Дерево — в основном потоке (папки и пресеты сразу), аудио — декодируется в фоне.
            let audio: [(String, String, Data)] = await MainActor.run { self.libPlaceFiles(read, into: into) }
            var loaded: [(String, SampleStore.Loaded)] = []
            for (folder, name, data) in audio {
                if let l = await SampleStore.decode(bytes: data, name: name, dir: dir) { loaded.append((folder, l)) }
            }
            let result = loaded
            await MainActor.run {
                for (_, l) in result { self.store.add(l.key, l.data) }
                self.libEdit { lib in
                    for (folder, l) in result { lib.addSample(folder, key: l.key, name: l.name) }
                }
                let n: Int = result.count + self.libImportedPresets
                self.libNote = n == 0 ? "Nothing to import: no audio, presets or folders found"
                    : "Imported \(n) item\(n == 1 ? "" : "s")"
            }
        }
    }

    /// Папки и пресеты — в дерево; аудио (папка, имя, байты) — на декодирование.
    private func libPlaceFiles(_ files: [(String, Data)], into: String) -> [(String, String, Data)] {
        var audio: [(String, String, Data)] = []
        var presets = 0
        var big: [String] = []
        var skipped = 0
        libEdit { lib in
            for (name, data) in files {
                let lower: String = name.lowercased()
                let zip: Zip.Reading? = lower.hasSuffix(".zip") ? Zip.check(data) : nil
                if let z = zip, z.tooLarge {
                    big.append(name)
                } else if let z = zip, let entries = z.entries {
                    skipped += z.skippedLarge
                    let r = lib.importZip(entries, into: into)
                    presets += r.presets
                    audio += r.audio
                } else if lower.hasSuffix("." + PresetFile.ext) {
                    let base: String = String(name.dropLast(PresetFile.ext.count + 1))
                    if let p = PresetFile.decode(data, fallback: base) {
                        lib.addPreset(into, p)
                        presets += 1
                    }
                } else {
                    audio.append((into, name, data))
                }
            }
        }
        libImportedPresets = presets
        if !big.isEmpty || skipped > 0 { warnZip(big, skipped: skipped) }
        return audio
    }

    /// Предупреждение: архивы больше 2 ГБ не импортированы, файлы больше 512 МБ в архивах пропущены.
    func warnZip(_ big: [String], skipped: Int) {
        var lines: [String] = []
        if !big.isEmpty {
            let one: Bool = big.count == 1
            lines.append(big.joined(separator: ", ") + (one ? " is" : " are") + " larger than 2 GB unpacked and "
                         + (one ? "was" : "were") + " not imported.")
        }
        if skipped > 0 {
            lines.append("\(skipped) file\(skipped == 1 ? "" : "s") larger than 512 MB inside the archive "
                         + (skipped == 1 ? "was" : "were") + " skipped.")
        }
        let text: String = lines.joined(separator: "\n")
        libWarning = libWarning.map { $0 + "\n" + text } ?? text
    }

    // MARK: — EXPORT (S11c)

    /// EXPORT: в выборе — отмеченные (один — файлом, несколько — .zip); иначе открытая папка (.zip), в корне — вся
    /// библиотека (Library.zip). done — временный файл для окна сохранения в «Файлы» (nil — нечего или ошибка).
    func libExport(_ done: @escaping @MainActor (URL?) -> Void) {
        let lib: Library = library
        let folder: String = libFolder
        var picks: [LibNode] = []
        if let picked = libPicked, !picked.isEmpty {
            picks = lib.children(folder).filter { picked.contains($0.id) }
        }
        let nodes: [LibNode] = picks
        let dir: URL = store.dir
        let cache: [String: SampleData] = store.samples
        Task.detached(priority: .userInitiated) {
            let tables: URL = WtWav.appDir()
            let bytes = LibraryBytes(sample: { SampleStore.wav(key: $0, dir: dir, cached: cache[$0]) },
                                     table: { try? Data(contentsOf: WtWav.url($0, in: tables)) })
            var name: String = ""
            var data: Data? = nil
            let here: LibNode? = lib.node(folder)
            if nodes.count == 1, nodes[0].kind != .folder {
                name = Library.fileName(nodes[0])
                data = lib.file(nodes[0], bytes)
            } else if !nodes.isEmpty {
                var e: [ZipEntry] = []
                for n in nodes { e += lib.entries(n, prefix: "", bytes) }
                name = Library.safe(here?.name ?? "Library") + ".zip"
                data = Zip.write(e)
            } else if let h = here {
                name = Library.fileName(h) + ".zip"
                data = Zip.write(lib.entries(h, prefix: "", bytes))
            } else if folder == Library.root {
                name = "Library.zip"
                data = Zip.write(lib.entries(inside: Library.root, bytes))
            }
            var url: URL? = nil
            if let d = data {
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("libexport", isDirectory: true)
                try? FileManager.default.removeItem(at: out)
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                let u = out.appendingPathComponent(name)
                if (try? d.write(to: u, options: .atomic)) != nil { url = u }
            }
            let result = url
            await MainActor.run { done(result) }
        }
    }

    // MARK: — SAVE HERE

    /// Имя по умолчанию в поле NAME: пресет — движок и номер, сэмпл — имя файла без расширения.
    var libDefaultName: String {
        guard let b = browser else { return "" }
        switch b {
        case .savePreset:
            let e: Int? = SynthKey.engine(track.sample)
            let base: String = e.flatMap { SynthEngines.engine($0)?.name } ?? "PRESET"
            let n: Int = library.nodes.filter { $0.kind == .preset && $0.name.hasPrefix(base) }.count
            return "\(base) \(n + 1)"
        case .saveSample(let key):
            return (sampleName(key) as NSString).deletingPathExtension
        default:
            return ""
        }
    }

    /// Папка сохранения (в RECORDINGS — в корень).
    var libSaveFolder: String {
        if libFolder == Library.recordings || libFolder == LibraryBuiltins.folderId { return Library.root }
        return libFolder
    }

    /// Узел с тем же именем (вопрос OVERWRITE / SAVE AS) или nil — можно сохранять.
    func libSameName(_ name: String) -> LibNode? {
        return library.sameName(libSaveFolder, name)
    }

    /// Сохранить (over — перезаписать этот узел); затем браузер — в загрузке.
    func libSave(_ name: String, over: String? = nil) {
        let into: String = libSaveFolder
        let i: Int = selectedTrack
        guard let b = browser else { return }
        switch b {
        case .savePreset:
            guard let p = track.preset(named: Library.clean(name)) else { return }
            var saved: SynthPreset = p
            libEdit { lib in
                if let id = over {
                    lib.overwrite(id, with: FolderItem(preset: p))
                    saved = lib.node(id)?.preset ?? p
                } else {
                    saved = lib.addPreset(into, p).preset ?? p
                }
            }
            edit { pr in pr.tracks[i].addItems([FolderItem(preset: saved)]) }
            libNote = "Saved preset " + saved.name
        case .saveSample(let key):
            // С сэмплом — его нарезка и варпинг на этой дорожке.
            let mk: SampleMarks = track.sampleMarks(key)
            libEdit { lib in
                if !mk.isEmpty { lib.remember(key, mk) }
                if let id = over {
                    lib.overwrite(id, with: FolderItem(sample: key))
                } else {
                    lib.addSample(into, key: key, name: name)
                }
            }
            libNote = "Saved sample " + Library.clean(name)
        default:
            return
        }
        browser = .load(steps: [])
    }

    /// Свободное имя («Name 2») — подсказка для SAVE AS.
    func libFreeName(_ name: String) -> String {
        return library.uniqueName(libSaveFolder, name)
    }
}

// MARK: — предпрослушка ▶ (S11b3)

extension AppModel {
    /// ▶: сэмпл — целиком, в исходной высоте, сразу на выход (мимо дорожек); пресет — одна нота через выбранную
    /// дорожку движком и ручками пресета (на дорожку не ставится). Звук не загружается, выбор не меняется.
    func libPreview(_ n: LibNode) {
        ensureAudio()
        if n.kind == .sample, let key = n.key {
            previewLibrarySample(key)
        } else if n.kind == .preset, let p = n.preset, channel == .track, selectedTrack < project.tracks.count {
            var pp: [String: Double] = p.params
            for id in AnalogMod.ids { if let v = p.value(id) { pp[id] = v } }
            let locks = NoteLocks(pp)
            audio.core.events.push(.presetNote(track: selectedTrack, note: Params.sampleRoot, hash: SoundKey.hash(p.sound),
                                               locks: locks))
        }
    }

    private func previewLibrarySample(_ key: String) {
        if store.data(key) != nil {
            startLibraryPreview(key)
            return
        }
        let dir: URL = store.dir
        Task.detached(priority: .userInitiated) {
            let d: SampleData? = SampleStore.read(key: key, dir: dir)
            await MainActor.run {
                guard let data = d else {
                    self.libNote = "This sample is no longer stored on this iPad"
                    return
                }
                self.store.add(key, data)
                self.startLibraryPreview(key)
            }
        }
    }

    private func startLibraryPreview(_ key: String) {
        // Снимок с сэмплом вне дорожек — раньше команды (колбэк берёт снимки до команд).
        if libPreviewKey != key {
            libPreviewKey = key
            publishAudio()
        }
        previewOn = true
        audio.core.events.push(.preview(hash: SoundKey.hash(key), a: 0, b: 1))
    }

    func stopLibraryPreview() {
        guard libPreviewKey != nil else { return }
        if previewOn { audio.core.events.push(.previewStop) }
        libPreviewKey = nil
        publishAudio()
    }

    // MARK: — таблицы WTABLE (S11b4)

    /// IMPORT в LOAD TABLE: WAV до 4 МБ — таблицами в открытую папку; размер кадра — из метки Serum, иначе вопрос.
    func libImportTables(_ urls: [URL]) {
        let into: String = libFolder == LibraryBuiltins.folderId ? Library.root : libFolder
        Task.detached(priority: .userInitiated) {
            var found: [TableImport] = []
            var tooBig: [String] = []
            for u in urls {
                let access = u.startAccessingSecurityScopedResource()
                defer { if access { u.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: u) else { continue }
                let name: String = (u.lastPathComponent as NSString).deletingPathExtension
                if data.count > WtWav.maxBytes {
                    tooBig.append(u.lastPathComponent)
                    continue
                }
                guard let w = WtWav.parse(data) else { continue }
                found.append(TableImport(name: name, folder: into, data: data, wav: w))
            }
            let result = found
            let big = tooBig
            await MainActor.run {
                var ask: [TableImport] = []
                for t in result {
                    if let c = t.wav.clm, WtWav.frameSizes.contains(c) { self.libAddTable(t, frameSize: c) } else { ask.append(t) }
                }
                self.libTableAsk += ask
                if !big.isEmpty {
                    self.libNote = big.joined(separator: ", ") + ": a wavetable must be up to 4 MB"
                } else if result.isEmpty {
                    self.libNote = "Nothing to import: no wavetable WAV files found"
                }
            }
        }
    }

    /// Ответ на вопрос о размере кадра (nil — CANCEL): таблица — в библиотеку, дальше — следующий файл.
    func libAnswerTable(_ size: Int?) {
        guard !libTableAsk.isEmpty else { return }
        let t: TableImport = libTableAsk.removeFirst()
        if let s = size { libAddTable(t, frameSize: s) }
    }

    /// WAV — в Tables (по ключу содержимого), узел таблицы — в папку.
    private func libAddTable(_ t: TableImport, frameSize: Int) {
        let key: String = SampleStore.key(t.data)
        let url: URL = WtWav.url(key, in: WtWav.appDir())
        if !FileManager.default.fileExists(atPath: url.path) { try? t.data.write(to: url, options: .atomic) }
        let tkey: String = WavetableKey.user(key, frameSize: frameSize)
        libEdit { $0.addTable(t.folder, key: tkey, name: t.name) }
        libNote = "Imported table " + t.name
    }

    /// Тап по таблице: на дорожку (UNDO).
    /// Тап по таблице: в папке дорожки — только она (как тап по сэмплу), звучит на дорожке.
    func libUseTable(_ key: String, name: String) {
        guard channel == .track else { return }
        editTrack { t in
            if let it = Track.tableItem(t, key, name) {
                _ = wavetables.table(key, source: .selection)
                t.setFolder([it])
            } else {
                t.table = key
            }
        }
        libNote = trackLabel(selectedTrack) + ": table " + name
    }

    /// LOAD выбора таблиц: в папке дорожки — только отмеченные таблицы (по порядку списка), первая звучит; стрелки
    /// под окном сэмпла переключают таблицы, ручки синта остаются. Затем браузер закрывается.
    func libLoadPickedTables(_ picked: Set<String>) {
        guard channel == .track else { return }
        let list: [LibNode] = libItems.filter { $0.kind == .table && picked.contains($0.id) }
        libPicked = nil
        let t: Track = track
        let items: [FolderItem] = list.compactMap { n in n.key.flatMap { Track.tableItem(t, $0, n.name) } }
        guard let first = items.first else { return }
        if let key = first.preset?.table { _ = wavetables.table(key, source: .selection) }
        editTrack { $0.setFolder(items) }
        libNote = trackLabel(selectedTrack) + ": \(items.count) tables"
        closeBrowser()
    }
}

extension Library {
    func isFolder(_ id: String) -> Bool {
        return id == Library.root || node(id)?.kind == .folder
    }
}
