import Core
import JAMboAudio
import Foundation

/// Нота сэмплов (индикация): у каждого сэмпла проекта, который есть в памяти, а ноты в проекте нет, — определить
/// в фоне (PitchDetect) и записать в проект без UNDO. Так нота есть, откуда бы сэмпл ни пришёл (библиотека, когда
/// сэмпл уже был в памяти после ▶, запись REC, старые проекты). Шум и ударные (nil) второй раз не считаются.
extension AppModel {
    func ensureRoots() {
        var keys = Set(project.files.keys)
        for t in project.tracks where !t.sample.isEmpty && SynthKey.engine(t.sample) == nil { keys.insert(t.sample) }
        var need: [(String, SampleData)] = []
        for k in keys where project.roots[k] == nil && !rootTried.contains(k) {
            guard let d = store.data(k) else { continue }
            rootTried.insert(k)
            need.append((k, d))
        }
        if need.isEmpty { return }
        let list = need
        #if DEBUG
        let operation = LifecycleTrace.operation("project.pitch_scan", async: true, details: "samples=\(list.count)")
        #endif
        Task.detached(priority: .utility) {
            #if DEBUG
            operation.phase("running")
            defer { operation.end() }
            #endif
            var found: [(String, Int)] = []
            for (k, d) in list {
                if let r = PitchDetect.root(d) { found.append((k, r)) }
            }
            let result = found
            if result.isEmpty { return }
            #if DEBUG
            operation.phase("waiting_main", details: "found=\(result.count)")
            #endif
            await MainActor.run {
                #if DEBUG
                operation.phase("applying")
                #endif
                self.mutatePlay({ p in
                    for (k, r) in result where p.roots[k] == nil { p.roots[k] = r }
                }, publish: false)
            }
        }
    }
}
