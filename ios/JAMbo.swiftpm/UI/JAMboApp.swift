import Core
import JAMboAudio
import Foundation
import SwiftUI

@main
struct JAMboApp: App {
    @State private var model = AppModel()

    init() {
        #if DEBUG
        LifecycleTrace.mark("app.init")
        let bundle = Bundle.main
        let modes = bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        LifecycleTrace.mark("app.bundle id=\(bundle.bundleIdentifier ?? "missing") background_modes=\(modes?.joined(separator: ",") ?? "missing")")
        #endif
        trace("app init")
    }
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ThemedRoot(model: model)
                .preferredColorScheme(model.appearance.scheme)
        }
        .onChange(of: phase) { _, newPhase in
            #if DEBUG
            LifecycleTrace.mark("scene.\(newPhase)")
            #endif
            switch newPhase {
            case .active: model.activate()
            case .background:
                #if DEBUG
                let saveStart = LifecycleTrace.uptime
                #endif
                model.flushAutosave()
                #if DEBUG
                LifecycleTrace.mark("scene.background.autosave.end", since: saveStart)
                #endif
                model.enterBackground()
            default: break
            }
        }
    }
}

/// Корень: подставляет тему по текущей схеме.
struct ThemedRoot: View {
    let model: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = trace("root view")
        let _ = Theme.use(scheme)
        // Смена темы iPad — раскладка заново: ячейки .equatable() (ручки, шаги, дорожки, картинки FX) сравнивают
        // только свои данные и без этого оставались в цветах прежней темы (заливка ручек MIX).
        RootView(model: model)
            .id(scheme)
            // Playgrounds может показывать системную строку поверх окна.
            // Видимая строка резервирует верхнюю безопасную область для всей раскладки.
            .statusBarHidden(false)
    }
}
