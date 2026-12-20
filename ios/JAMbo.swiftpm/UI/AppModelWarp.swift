import Core
import JAMboAudio
import Foundation

// WARP в редакторе сэмпла (docs/ai/sound-sampler.md): метки варпинга сэмпла выбранной дорожки, BPM файла, GRID,
// AUTO WARP, CLEAR WARP, ▶ по карте. Каждое действие — одна запись UNDO (перетаскивание — жестом).

extension AppModel {
    var editorWarpInfo: WarpInfo {
        return track.warpInfo(editorKey)
    }

    func warpDetectedBpm(_ d: SampleData, info: WarpInfo? = nil) -> Double {
        let w = info ?? editorWarpInfo
        if w.isOff { return d.loopBpm }
        if !w.marks.isEmpty && w.gridOrigin == nil { return d.loopBpm > 0 ? d.loopBpm : WarpMap.fallbackBpm }
        return d.warpAnalysis?.bpm ?? 0
    }

    func warpBpm(_ d: SampleData) -> Double? {
        return WarpMap.sourceBpm(editorWarpInfo, detected: warpDetectedBpm(d))
    }

    func warpMap(_ d: SampleData) -> WarpMap {
        return WarpMap(editorWarpInfo, frames: d.frames, bpm: warpBpm(d) ?? WarpMap.fallbackBpm)
    }

    func toggleWarp() {
        if previewOn { audio.core.events.push(.previewStop) }
        releaseFlag()
        warpSel = nil
        editorWarp.toggle()
    }

    /// Свой BPM файла (nil — определённый сам).
    func setWarpBpm(_ v: Double?) {
        let key = editorKey
        guard let d = sample(key) else { return }
        let detected = warpDetectedBpm(d)
        editTrack { t in t.setWarpBpm(key, v, frames: d.frames, detectedBpm: detected) }
        if warpAnalysisFailedKey == key { warpAnalysisFailedKey = nil }
    }

    func autoWarp() {
        let key = editorKey
        guard !key.isEmpty, let d = sample(key) else { return }
        let manual = editorWarpInfo.bpm
        let analysis = manual == nil ? d.warpAnalysis : WarpAnalysis.detect(d, bpm: manual)
        guard let analysis else {
            warpAnalysisFailedKey = key
            return
        }
        if warpAnalysisFailedKey == key { warpAnalysisFailedKey = nil }
        warpSel = nil
        editTrack { $0.autoWarp(key, analysis: analysis) }
    }

    func setWarpDownbeat(_ idx: Int?) {
        let key = editorKey
        guard let d = sample(key) else { return }
        var at = 0.0
        if let idx {
            let marks = editorWarpInfo.marks
            guard marks.indices.contains(idx) else { return }
            at = marks[idx].at
        }
        let detected = warpDetectedBpm(d)
        editTrack { $0.setWarpDownbeat(key, at: at, frames: d.frames, detectedBpm: detected) }
    }

    func clearWarp() {
        let key = editorKey
        guard let d = sample(key) else { return }
        warpSel = nil
        let detected = warpDetectedBpm(d)
        editTrack { $0.clearWarp(key, frames: d.frames, detectedBpm: detected) }
    }

    /// Новая метка в доле длины f (на своей доле — звук не меняется).
    func addWarp(at f: Double) {
        let key = editorKey
        guard !key.isEmpty, let d = sample(key) else { return }
        let det = warpDetectedBpm(d)
        warpSel = nil
        editTrack { t in t.addWarp(key, at: f, frames: d.frames, detectedBpm: det) }
    }

    /// Метка начала сэмпла (нет — ставится на своей доле); номер 0.
    func warpStartMark() -> Int {
        let key = editorKey
        guard !key.isEmpty, let d = sample(key) else { return -1 }
        let det = warpDetectedBpm(d)
        var k = 0
        editTrack { t in k = t.warpStart(key, frames: d.frames, detectedBpm: det) }
        return k
    }

    func moveWarp(_ idx: Int, beat: Double) {
        let key = editorKey
        if key.isEmpty { return }
        editTrack { t in t.moveWarp(key, idx, beat: beat) }
    }

    /// Верхний флажок: метка idx — в место сэмпла at (доля длины) на долю beat.
    func placeWarp(_ idx: Int, at: Double, beat: Double) {
        let key = editorKey
        guard !key.isEmpty, let d = sample(key) else { return }
        editTrack { t in t.placeWarp(key, idx, at: at, beat: beat, frames: d.frames) }
    }

    func deleteWarp(_ idx: Int) {
        let key = editorKey
        if key.isEmpty { return }
        warpSel = nil
        editTrack { t in t.deleteWarp(key, idx) }
    }

    /// ▶ в режиме WARP: весь сэмпл нотой дорожки в Rate Stretch по карте (в темпе проекта); повторный тап — стоп.
    func toggleWarpPreview() {
        ensureAudio()
        if previewOn {
            audio.core.events.push(.previewStop)
            return
        }
        let key = editorKey
        guard !key.isEmpty, let d = sample(key) else { return }
        previewOn = true
        audio.core.events.push(.warpPreview(track: selectedTrack, hash: SoundKey.hash(key), sourceBpm: warpBpm(d)))
    }
}
