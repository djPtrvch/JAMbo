import Core
import JAMboAudio
import Foundation

// GRANULAR: SOURCE загружает пул сэмплов дорожки. Длина активного сэмпла — для POSITION, огибающая — для иконки.

extension AppModel {
    /// Одиночная загрузка и LOAD выбора используют один порядок сэмплов.
    func libUseSources(_ nodes: [LibNode]) {
        guard channel == .track else { return }
        let sources: [(String, String)] = nodes.compactMap { node in
            guard node.kind == .sample, let key = node.key else { return nil }
            return (key, node.name)
        }
        guard !sources.isEmpty else { return }
        let id = track.id
        libUseSamples(sources) { [weak self] ok in
            guard let self = self, ok else { return }
            self.loadGrainSources(sources, trackID: id)
        }
    }

    /// IMPORT в SOURCE: аудиофайлы попадают в открытую папку библиотеки и в пул дорожки.
    func sourceImport(_ urls: [URL]) {
        guard channel == .track else { return }
        let dir = store.dir
        let id = track.id
        let into = libFolder == LibraryBuiltins.folderId ? Library.root : libFolder
        Task.detached(priority: .userInitiated) {
            var loaded: [SampleStore.Loaded] = []
            for u in urls {
                if let l = await SampleStore.decodeMedia(u, dir: dir) { loaded.append(l) }
            }
            let result = loaded
            await MainActor.run {
                guard !result.isEmpty else {
                    self.libNote = "Nothing to import: no audio found"
                    return
                }
                for l in result { self.store.add(l.key, l.data) }
                self.samplesVersion += 1
                self.libEdit { lib in
                    for l in result { _ = lib.addSample(into, key: l.key, name: l.name) }
                }
                self.mutatePlay({ p in
                    for l in result {
                        if p.files[l.key] == nil { p.files[l.key] = l.name }
                        if p.roots[l.key] == nil, let root = l.root { p.roots[l.key] = root }
                    }
                }, publish: false)
                self.loadGrainSources(result.map { ($0.key, $0.name) }, trackID: id)
            }
        }
    }

    private func loadGrainSources(_ sources: [(key: String, name: String)], trackID: Int) {
        guard browser == .source, channel == .track, track.id == trackID,
              SynthKey.engine(track.sample) == Jambo.granular else { return }
        editTrack { _ = $0.setGrainSources(sources) }
        closeBrowser()
    }

    /// Огибающая сэмпла SOURCE для иконки GRANULAR (кэш по ключу); сэмпла нет или он не загружен — nil.
    func grainPeaks(_ key: String) -> [Double]? {
        if let p = grainPeakCache[key] { return p }
        guard let s = sample(key) else { return nil }
        let p: [Double] = EngineIcons.samplePeaks(s)
        if grainPeakCache.count > 16 { grainPeakCache.removeAll() }
        grainPeakCache[key] = p
        return p
    }

    /// Длина сэмпла GRANULAR выбранной дорожки → значение POSITION на ручке (секунды).
    func updateGrainSeconds() {
        let i: Int = selectedTrack
        guard i < project.tracks.count else {
            TexGran.sourceSeconds = 0
            return
        }
        let t: Track = project.tracks[i]
        guard SynthKey.engine(t.sample) == Jambo.granular, let s = sample(t.grain) else {
            TexGran.sourceSeconds = 0
            return
        }
        TexGran.sourceSeconds = Double(s.frames) / AudioCore.sampleRate
    }
}
